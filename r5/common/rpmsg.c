#include <string.h>
#include "hw.h"
#include "rpmsg.h"
#include "rsc_table.h"
#include "trace.h"

struct vring_desc {
	uint64_t addr;
	uint32_t len;
	uint16_t flags;
	uint16_t next;
};

struct vring_avail {
	uint16_t flags;
	uint16_t idx;
	uint16_t ring[];
};

struct vring_used_elem {
	uint32_t id;
	uint32_t len;
};

struct vring_used {
	uint16_t flags;
	uint16_t idx;
	struct vring_used_elem ring[];
};

struct vring {
	unsigned int num;
	volatile struct vring_desc *desc;
	volatile struct vring_avail *avail;
	volatile struct vring_used *used;
	uint16_t last_avail;
};

struct rpmsg_hdr {
	uint32_t src;
	uint32_t dst;
	uint32_t reserved;
	uint16_t len;
	uint16_t flags;
	uint8_t data[];
} __attribute__((packed));

struct rpmsg_ns_msg {
	char name[32];
	uint32_t addr;
	uint32_t flags;
} __attribute__((packed));

static struct vring tx_vring;	/* vring0: Linux "input" queue */
static struct vring rx_vring;	/* vring1: Linux "output" queue */

/* Legacy split-ring layout, as used by remoteproc */
static void vring_init(struct vring *vr, uint32_t da, unsigned int num)
{
	uintptr_t used;

	vr->num = num;
	vr->desc = (volatile struct vring_desc *)da;
	vr->avail = (volatile struct vring_avail *)(da + num * sizeof(struct vring_desc));
	used = (uintptr_t)&vr->avail->ring[num] + sizeof(uint16_t);
	used = (used + VRING_ALIGN - 1) & ~(uintptr_t)(VRING_ALIGN - 1);
	vr->used = (volatile struct vring_used *)used;
	vr->last_avail = 0;
}

/* Takes the next buffer Linux made available; returns its descriptor id. */
static int vring_get(struct vring *vr, void **buf, uint32_t *len)
{
	uint16_t head;

	if (vr->last_avail == vr->avail->idx)
		return -1;
	dmb();
	head = vr->avail->ring[vr->last_avail % vr->num];
	vr->last_avail++;
	*buf = (void *)(uintptr_t)vr->desc[head].addr;
	*len = vr->desc[head].len;
	return head;
}

/* Hands a buffer back to Linux. */
static void vring_put(struct vring *vr, uint16_t head, uint32_t len)
{
	uint16_t idx = vr->used->idx;

	vr->used->ring[idx % vr->num].id = head;
	vr->used->ring[idx % vr->num].len = len;
	dmb();
	vr->used->idx = idx + 1;
	dsb();
}

static void kick_linux(void)
{
	REG32(ipi_base() + IPI_TRIG) = IPI_MASK_CH7;
}

void rpmsg_init(void)
{
	trace("waiting for Linux virtio driver\n");
	while (!(resource_table.vdev.status & VIRTIO_CONFIG_S_DRIVER_OK))
		;
	dmb();
	vring_init(&tx_vring, resource_table.vdev.vring[0].da, resource_table.vdev.vring[0].num);
	vring_init(&rx_vring, resource_table.vdev.vring[1].da, resource_table.vdev.vring[1].num);
	trace("vrings at %p / %p\n", (void *)tx_vring.desc, (void *)rx_vring.desc);
}

int rpmsg_send(uint32_t src, uint32_t dst, const void *data, size_t len)
{
	struct rpmsg_hdr *hdr;
	void *buf;
	uint32_t buf_len;
	int head;

	head = vring_get(&tx_vring, &buf, &buf_len);
	if (head < 0)
		return -1;

	if (len > buf_len - sizeof(*hdr))
		len = buf_len - sizeof(*hdr);
	hdr = buf;
	hdr->src = src;
	hdr->dst = dst;
	hdr->reserved = 0;
	hdr->len = len;
	hdr->flags = 0;
	memcpy(hdr->data, data, len);

	vring_put(&tx_vring, head, sizeof(*hdr) + len);
	kick_linux();
	return 0;
}

int rpmsg_announce(const char *name, uint32_t addr)
{
	struct rpmsg_ns_msg ns;
	size_t i;

	memset(&ns, 0, sizeof(ns));
	for (i = 0; name[i] && i < sizeof(ns.name) - 1; i++)
		ns.name[i] = name[i];
	ns.addr = addr;
	ns.flags = 0;	/* create */
	return rpmsg_send(addr, RPMSG_NS_ADDR, &ns, sizeof(ns));
}

int rpmsg_poll(rpmsg_rx_cb cb, void *ctx)
{
	uintptr_t ipi = ipi_base();
	int count = 0;
	void *buf;
	uint32_t len;
	int head;

	/* Ack the IPI so Linux's mailbox sees the message as delivered */
	if (REG32(ipi + IPI_ISR) & IPI_MASK_CH7)
		REG32(ipi + IPI_ISR) = IPI_MASK_CH7;

	while ((head = vring_get(&rx_vring, &buf, &len)) >= 0) {
		struct rpmsg_hdr *hdr = buf;

		if (cb)
			cb(hdr->src, hdr->dst, hdr->data, hdr->len, ctx);
		vring_put(&rx_vring, head, len);
		count++;
	}
	if (count)
		kick_linux();
	return count;
}
