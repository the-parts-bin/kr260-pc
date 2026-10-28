// SPDX-License-Identifier: GPL-2.0-only
/*
 * UIO driver for the KR260 PC platform shell (core/rtl/pc_shell.v).
 *
 *   map 0  "regs"    the shell's registers
 *   map 1  "buffer"  DMA buffer for the PL (frame buffers, later guest RAM),
 *                    allocated at probe from the device's memory-region
 *                    (a dedicated CMA pool), "buffer-size" bytes
 *
 * The buffer's physical address is in /sys/class/uio/uioN/maps/map1/addr;
 * software programs it into the shell (FB_BASE) before enabling DMA. On
 * removal the driver stops the shell's DMA before freeing the buffer.
 *
 * The shell's interrupt (a disk request, a byte from the machine; the
 * sources in its IRQ_ENABLE register) is a level: the handler masks it, and
 * a read() of /dev/uioN returns; software handles what is pending and
 * write()s 1 to unmask it.
 */

#include <linux/delay.h>
#include <linux/interrupt.h>
#include <linux/dma-mapping.h>
#include <linux/io.h>
#include <linux/mm.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/of_reserved_mem.h>
#include <linux/platform_device.h>
#include <linux/uio_driver.h>

#define PCSHELL_REG_ID		0x000
#define PCSHELL_REG_VERSION	0x004
#define PCSHELL_REG_CTRL	0x008
#define PCSHELL_ID		0x50435348	/* "PCSH" */

struct pcshell {
	struct device *dev;
	struct uio_info info;
	void __iomem *regs;
	spinlock_t lock;
	unsigned long masked;	/* bit 0: the interrupt is masked */
	void *buf;
	dma_addr_t buf_dma;
	size_t buf_size;
};

static int pcshell_mmap(struct uio_info *info, struct vm_area_struct *vma)
{
	struct pcshell *pc = info->priv;
	unsigned long size = vma->vm_end - vma->vm_start;
	unsigned long mi = vma->vm_pgoff;
	int ret;

	switch (mi) {
	case 0:
		if (size > info->mem[0].size)
			return -EINVAL;
		vma->vm_page_prot = pgprot_noncached(vma->vm_page_prot);
		return io_remap_pfn_range(vma, vma->vm_start,
					  info->mem[0].addr >> PAGE_SHIFT,
					  size, vma->vm_page_prot);
	case 1:
		if (size > pc->buf_size)
			return -EINVAL;
		/* dma_mmap_coherent() takes the offset from vm_pgoff */
		vma->vm_pgoff = 0;
		ret = dma_mmap_coherent(pc->dev, vma, pc->buf, pc->buf_dma, size);
		vma->vm_pgoff = mi;
		return ret;
	default:
		return -EINVAL;
	}
}

static irqreturn_t pcshell_irq(int irq, struct uio_info *info)
{
	struct pcshell *pc = info->priv;

	spin_lock(&pc->lock);
	if (!__test_and_set_bit(0, &pc->masked))
		disable_irq_nosync(irq);
	spin_unlock(&pc->lock);
	return IRQ_HANDLED;
}

static int pcshell_irqcontrol(struct uio_info *info, s32 on)
{
	struct pcshell *pc = info->priv;
	unsigned long flags;

	spin_lock_irqsave(&pc->lock, flags);
	if (on) {
		if (__test_and_clear_bit(0, &pc->masked))
			enable_irq(info->irq);
	} else {
		if (!__test_and_set_bit(0, &pc->masked))
			disable_irq_nosync(info->irq);
	}
	spin_unlock_irqrestore(&pc->lock, flags);
	return 0;
}

static void pcshell_stop_dma(struct pcshell *pc)
{
	/* Lets in-flight bursts finish (they take microseconds) */
	writel(0, pc->regs + PCSHELL_REG_CTRL);
	msleep(20);
}

static int pcshell_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct resource *res;
	struct pcshell *pc;
	u64 size = SZ_64M;
	u32 id;
	int irq, ret;

	pc = devm_kzalloc(dev, sizeof(*pc), GFP_KERNEL);
	if (!pc)
		return -ENOMEM;
	pc->dev = dev;
	spin_lock_init(&pc->lock);

	pc->regs = devm_platform_get_and_ioremap_resource(pdev, 0, &res);
	if (IS_ERR(pc->regs))
		return PTR_ERR(pc->regs);

	id = readl(pc->regs + PCSHELL_REG_ID);
	if (id != PCSHELL_ID) {
		dev_err(dev, "no shell at %pa (ID %08x)\n", &res->start, id);
		return -ENODEV;
	}

	ret = of_reserved_mem_device_init(dev);
	if (ret && ret != -ENODEV)
		return dev_err_probe(dev, ret, "memory-region\n");

	ret = dma_set_mask_and_coherent(dev, DMA_BIT_MASK(40));
	if (ret)
		goto err_mem;

	of_property_read_u64(dev->of_node, "buffer-size", &size);
	pc->buf_size = PAGE_ALIGN(size);
	pc->buf = dma_alloc_coherent(dev, pc->buf_size, &pc->buf_dma, GFP_KERNEL);
	if (!pc->buf) {
		dev_err(dev, "cannot allocate %zu MiB\n", pc->buf_size >> 20);
		ret = -ENOMEM;
		goto err_mem;
	}

	pc->info.name = "pcshell";
	pc->info.version = "1";
	/* The interrupt, if the device tree gives one (else software polls) */
	irq = platform_get_irq_optional(pdev, 0);
	if (irq > 0) {
		pc->info.irq = irq;
		pc->info.handler = pcshell_irq;
		pc->info.irqcontrol = pcshell_irqcontrol;
	} else {
		pc->info.irq = UIO_IRQ_NONE;
	}
	pc->info.mmap = pcshell_mmap;
	pc->info.priv = pc;
	pc->info.mem[0].name = "regs";
	pc->info.mem[0].addr = res->start;
	pc->info.mem[0].size = PAGE_ALIGN(resource_size(res));
	pc->info.mem[0].memtype = UIO_MEM_PHYS;
	pc->info.mem[1].name = "buffer";
	pc->info.mem[1].addr = pc->buf_dma;
	pc->info.mem[1].size = pc->buf_size;
	pc->info.mem[1].memtype = UIO_MEM_PHYS;	/* mmap()ed by pcshell_mmap */

	ret = uio_register_device(dev, &pc->info);
	if (ret)
		goto err_buf;

	platform_set_drvdata(pdev, pc);
	dev_info(dev, "shell v%u, %zu MiB buffer at %pad, irq %ld\n",
		 readl(pc->regs + PCSHELL_REG_VERSION), pc->buf_size >> 20,
		 &pc->buf_dma, pc->info.irq);
	return 0;

err_buf:
	dma_free_coherent(dev, pc->buf_size, pc->buf, pc->buf_dma);
err_mem:
	of_reserved_mem_device_release(dev);
	return ret;
}

static void pcshell_remove(struct platform_device *pdev)
{
	struct pcshell *pc = platform_get_drvdata(pdev);

	uio_unregister_device(&pc->info);
	pcshell_stop_dma(pc);
	dma_free_coherent(pc->dev, pc->buf_size, pc->buf, pc->buf_dma);
	of_reserved_mem_device_release(pc->dev);
}

static const struct of_device_id pcshell_of_match[] = {
	{ .compatible = "kr260,pc-shell" },
	{ }
};
MODULE_DEVICE_TABLE(of, pcshell_of_match);

static struct platform_driver pcshell_driver = {
	.driver = {
		.name = "pcshell",
		.of_match_table = pcshell_of_match,
	},
	.probe = pcshell_probe,
	.remove = pcshell_remove,
};
module_platform_driver(pcshell_driver);

MODULE_DESCRIPTION("KR260 PC platform shell");
MODULE_LICENSE("GPL");
