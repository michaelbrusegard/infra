/*
 * Reset, vectors and interrupt entry for the Forte IT8252 (NDS32 V3, little
 * endian, reduced register set), in application slot B. The reset sequence
 * repeats the stock one at 0x2400 step for step.
 */

#define FAULT_EXCEPTION 1
#define FAULT_VECTOR 2

/*
 * Vector table. The linker places it at address 0 with its bytes stored in the
 * last 1 KiB page of slot B (0x31400), because that page holds the stock table:
 * its first entry only reaches 0x20400 when it runs from address 0. Entries are
 * 4 bytes (reset clears IVB.ESZ). Order per the NDS32 vector layout, which
 * the stock tables in this firmware family follow: 0 reset, 1-7 exceptions,
 * 8 syscall, 9 + n hardware interrupt n. The INTC drives HW1, the only one
 * stock unmasks in INT_MASK.
 */
	.section .vectors, "ax"
	.global __vectors
__vectors:
	j	_reset			/* 0 reset / NMI */
	.rept 8				/* 1-7 exceptions, 8 syscall */
	j	__exception
	.endr
	j	__stray_vector		/* 9 HW0 */
	j	__irq_intc		/* 10 HW1: INTC */
	.rept 14			/* 11-24 HW2-HW15 */
	j	__stray_vector
	.endr
	.global __vectors_end
__vectors_end:

/* Zero all of DLM, which also zeroes .bss (stock clears 0x3000 bytes), then copy .data from flash. */
	.macro init_ram
	la	$r0, __dlm_start
	la	$r1, __dlm_end
	movi	$r2, 0
1:	swi.bi	$r2, [$r0], 4
	bne	$r0, $r1, 1b
	la	$r0, __data_load
	la	$r1, __data_start
	la	$r2, __data_end
	beq	$r1, $r2, 3f
2:	lwi.bi	$r3, [$r0], 4
	swi.bi	$r3, [$r1], 4
	bne	$r1, $r2, 2b
3:
	.endm

/*
 * Reset. Must link at 0x2400, the stock entry (0x20400 in slot B): the vector
 * page jumps there and the stock reset is the only entry point the slot is
 * known to have.
 */
	.section .text.reset, "ax"
	.global _reset
	.type _reset, @function
_reset:
	/*
	 * Not in stock: a hardware reset leaves GIE clear, but the slot may also be
	 * entered by a jump, and nothing below may be interrupted before $sp is set.
	 */
	setgie.d
	dsb
	/* GCTRL IVTBAR = 0: vectors at address 0 (stock 0x2400) */
	li	$r1, 0x00F02041
	movi	$r0, 0
	sbi	$r0, [$r1]
	/* ILMB = 0xf (stock 0x240c) */
	movi	$r0, 0xf
	mtsr	$r0, $ilmb
	/* INT_MASK: clear bit 31 (stock 0x2412) */
	mfsr	$r0, $int_mask
	li	$r1, 0x7fffffff
	and	$r0, $r0, $r1
	mtsr	$r0, $int_mask
	/* IVB: clear ESZ, 4-byte vector entries (stock 0x2424) */
	mfsr	$r1, $ivb
	li	$r0, 0xc000
	or	$r1, $r1, $r0
	xor	$r1, $r1, $r0
	mtsr	$r1, $ivb
	isb
	/* PSW: interrupt level 0, GIE stays clear; IPSW = PSW | GIE (stock 0x2438) */
	mfsr	$r0, $psw
	ori	$r0, $r0, 0x6
	xori	$r0, $r0, 0x6
	mtsr	$r0, $psw
	ori	$r0, $r0, 0x1
	mtsr	$r0, $ipsw
	isb
	/* DLMB = 0x80001: data local memory at 0x80000 (stock 0x2454) */
	li	$r0, 0x00080001
	mtsr	$r0, $dlmb
	dsb
	la	$gp, _SDA_BASE_
	la	$sp, __stack_top
	init_ram
	/*
	 * The gate returns only when this boot is to run QMK, otherwise it hands
	 * over to factory recovery. QMK then starts from freshly initialised RAM.
	 */
	jal	it8252_gate
	la	$sp, __stack_top
	init_ram
	/*
	 * Stock calls two routines here only when $r15 is zero on entry: 0x34c6,
	 * an empty function, and 0x7704, which latches GCTRL RSTS. Neither is
	 * needed to run, so both are left out.
	 */
	jal	main
4:	j	4b
	.size _reset, . - _reset

/*
 * INTC interrupt (HW1). The hardware has cleared PSW.GIE and saved PC and PSW
 * in IPC/IPSW, so nothing nests. This saves the registers the reduced-register
 * ABI lets a C function clobber: r0-r5, r15 (ta) and lp. That is complete only
 * for -mreduced-regs code that does not touch $d0/$d1, which the tests check.
 * 32 bytes keep the stack 8-byte aligned.
 */
	.text
	.global __irq_intc
	.type __irq_intc, @function
__irq_intc:
	smw.adm	$r15, [$sp], $r15, 0x2
	smw.adm	$r0, [$sp], $r5, 0x0
	jal	it8252_irq_dispatch
	lmw.bim	$r0, [$sp], $r5, 0x0
	lmw.bim	$r15, [$sp], $r15, 0x2
	iret
	.size __irq_intc, . - __irq_intc

/*
 * Anything else stops here with its cause in it8252_fault for a debugger.
 * These never return, so they clobber r0 and r1 and do not touch the stack.
 */
	.global __exception
	.type __exception, @function
__exception:
	movi	$r1, FAULT_EXCEPTION
	j	__fault
	.size __exception, . - __exception

	.global __stray_vector
	.type __stray_vector, @function
__stray_vector:
	movi	$r1, FAULT_VECTOR
	.size __stray_vector, . - __stray_vector
__fault:
	/*
	 * A fault can come before reset has mapped DLM; map it again so the
	 * record and the handoff's stack don't fault in turn.
	 */
	li	$r0, 0x00080001
	mtsr	$r0, $dlmb
	dsb
	la	$gp, _SDA_BASE_
	la	$sp, __stack_top
	la	$r0, it8252_fault
	swi	$r1, [$r0 + 0]
	mfsr	$r1, $itype
	swi	$r1, [$r0 + 4]
	mfsr	$r1, $ipc
	swi	$r1, [$r0 + 8]
	mfsr	$r1, $ipsw
	swi	$r1, [$r0 + 12]
	j	it8252_recovery_handoff
