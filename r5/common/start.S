/*
 * Cortex-R5 reset/vector code. Linux (remoteproc) loads the image into TCM
 * and releases the core from reset with low vectors (0x0 = ATCM).
 */
	.syntax unified
	.arm

	.section .vectors, "ax"
	.global _vectors
_vectors:
	b	_reset
	b	_undef
	b	_svc
	b	_pabort
	b	_dabort
	nop
	b	_irq
	b	_fiq

	.text
_reset:
	/* MPU, caches and alignment checks off until mpu_init() */
	mrc	p15, 0, r0, c1, c0, 0
	bic	r0, r0, #(1 << 0)		/* M */
	bic	r0, r0, #(1 << 1)		/* A */
	bic	r0, r0, #(1 << 2)		/* C */
	bic	r0, r0, #(1 << 12)		/* I */
	mcr	p15, 0, r0, c1, c0, 0
	isb

	/* One stack per exception mode, IRQ/FIQ masked */
	cps	#0x12				/* IRQ */
	ldr	sp, =__irq_stack_top
	cps	#0x11				/* FIQ */
	ldr	sp, =__fiq_stack_top
	cps	#0x17				/* abort */
	ldr	sp, =__abt_stack_top
	cps	#0x1b				/* undefined */
	ldr	sp, =__und_stack_top
	cps	#0x13				/* SVC: main runs here */
	ldr	sp, =__stack_top

	/* Enable the VFP (cp10/cp11 full access, FPEXC.EN) */
	mrc	p15, 0, r0, c1, c0, 2
	orr	r0, r0, #(0xf << 20)
	mcr	p15, 0, r0, c1, c0, 2
	isb
	mov	r0, #(1 << 30)
	vmsr	fpexc, r0

	/* Zero .bss */
	ldr	r0, =__bss_start
	ldr	r1, =__bss_end
	mov	r2, #0
1:	cmp	r0, r1
	strlo	r2, [r0], #4
	blo	1b

	bl	mpu_init
	bl	main
2:	wfi
	b	2b

	/* Unhandled exceptions park the core; check the trace buffer */
	.weak	_undef, _svc, _pabort, _dabort, _irq, _fiq
_undef:
_svc:
_pabort:
_dabort:
_irq:
_fiq:
	b	.
