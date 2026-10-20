/*
 * Split-mode R5 memory map (each core sees its own TCM at the same local
 * addresses): 64 KiB ATCM for code, 64 KiB BTCM for data and stacks.
 */
ENTRY(_vectors)

MEMORY
{
	ATCM (rx)  : ORIGIN = 0x00000000, LENGTH = 64K
	BTCM (rw)  : ORIGIN = 0x00020000, LENGTH = 64K
}

STACK_SIZE     = 0x2000;
EXC_STACK_SIZE = 0x100;

SECTIONS
{
	.vectors : { KEEP(*(.vectors)) } > ATCM
	.text    : { *(.text .text.*) } > ATCM
	.rodata  : { *(.rodata .rodata.*) } > ATCM
	.ARM.exidx : { *(.ARM.exidx*) } > ATCM

	/* Read by Linux from the ELF and updated in place at runtime */
	.resource_table : ALIGN(8) { KEEP(*(.resource_table)) } > BTCM

	.data : { *(.data .data.*) } > BTCM

	.bss (NOLOAD) : ALIGN(4) {
		__bss_start = .;
		*(.bss .bss.* COMMON)
		. = ALIGN(4);
		__bss_end = .;
	} > BTCM

	.stack (NOLOAD) : ALIGN(8) {
		. += STACK_SIZE;
		__stack_top = .;
		. += EXC_STACK_SIZE;
		__irq_stack_top = .;
		. += EXC_STACK_SIZE;
		__fiq_stack_top = .;
		. += EXC_STACK_SIZE;
		__abt_stack_top = .;
		. += EXC_STACK_SIZE;
		__und_stack_top = .;
	} > BTCM
}
