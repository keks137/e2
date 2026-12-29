package rexcode_jvm

// =============================================================================
// SECTION: Encoding fundamentals  (the table-driven codec vocabulary)
// =============================================================================
//
// A JVM bytecode instruction is:
//
//     [0xC4 wide?] opcode  operand_bytes*
//
// All multi-byte immediates are big-endian (JVMS §4, §6.5). Every opcode has a
// single fixed immediate layout (with `tableswitch`/`lookupswitch` carrying
// 0..3 bytes of 4-byte alignment padding relative to the start of the method's
// code array, and `wide` extending `iload`/`lload`/`fload`/`dload`/`aload`/
// `istore`/`lstore`/`fstore`/`dstore`/`astore`/`ret`/`iinc`).

Encoding_Flags :: bit_field u8 {
	control: bool | 1, // branch / switch / return / throw / invoke / jsr / ret
	memory:  bool | 1, // field / array / object allocation / monitor access
	branch:  bool | 1, // carries a signed PC-relative branch target
	invoke:  bool | 1, // method invocation instruction
	wide_ok: bool | 1, // may be preceded by the 0xC4 `wide` prefix
	_:       u8   | 3,
}

// How the operand bytes following the opcode are encoded on the wire.
Imm_Kind :: enum u8 {
	NONE,
	I8,              // bipush: signed byte
	I16,             // sipush: signed 16-bit big-endian
	U8_CP,           // ldc: unsigned 8-bit constant-pool index
	U16_CP,          // ldc_w, ldc2_w, get*/put*, invoke{virtual,special,static}, new, anewarray, checkcast, instanceof
	U8_LOCAL,        // [ilfda]load, [ilfda]store, ret: u8 local index (u16be when widened)
	IINC,            // iinc: u8 local index + i8 delta (u16be + i16be when widened)
	BRANCH16,        // if*, if_icmp*, if_acmp*, ifnull, ifnonnull, goto, jsr: i16be PC-relative
	BRANCH32,        // goto_w, jsr_w: i32be PC-relative
	ATYPE,           // newarray: u8 array type code (4..11)
	INVOKEINTERFACE, // index: u16be, count: u8 (1..255), zero: u8 (0)
	INVOKEDYNAMIC,   // index: u16be, zero: u8 (0), zero: u8 (0)
	MULTIANEWARRAY,  // index: u16be, dimensions: u8 (1..255)
	TABLESWITCH,     // <0-3 pad>, default: i32be, low: i32be, high: i32be, offsets[high-low+1]: i32be
	LOOKUPSWITCH,    // <0-3 pad>, default: i32be, npairs: i32be, (match: i32be, offset: i32be)[npairs]
}

Encoding :: struct #packed {
	mnemonic: Opcode,         // 2 -- table index parity
	opcode:   u8,             // 1 -- wire opcode byte (0x00..=0xFF)
	imm:      Imm_Kind,       // 1 -- immediate layout
	flags:    Encoding_Flags, // 1
	inputs:   i8,             // 1 -- stack slots consumed; -1 when variable / context-dependent
	outputs:  i8,             // 1 -- stack slots produced; -1 when variable / context-dependent
	_:        u8,             // 1 -- padding
}
#assert(size_of(Encoding) == 8)

@(require_results)
encoding_form :: #force_inline proc "contextless" (opcode: Opcode) -> ^Encoding {
	return &ENCODING_TABLE[opcode]
}

// Return the number of zero padding bytes needed immediately after the opcode
// byte of a `tableswitch` or `lookupswitch` at offset `pc` so the following
// 32-bit `default` operand begins on a 4-byte boundary.
@(require_results)
switch_pad_len :: #force_inline proc "contextless" (pc: u32) -> u32 {
	return (4 - ((pc + 1) & 3)) & 3
}

// -----------------------------------------------------------------------------
// Big-endian byte stream helpers
// -----------------------------------------------------------------------------

@(require_results)
read_u8 :: #force_inline proc "contextless" (data: []u8, off: ^u32) -> (v: u8, ok: bool) {
	if off^ >= u32(len(data)) {
		return
	}
	v = data[off^]
	off^ += 1
	ok = true
	return
}

@(require_results)
read_i8 :: #force_inline proc "contextless" (data: []u8, off: ^u32) -> (v: i8, ok: bool) {
	b := read_u8(data, off) or_return
	return i8(b), true
}

@(require_results)
read_u16be :: #force_inline proc "contextless" (data: []u8, off: ^u32) -> (v: u16, ok: bool) {
	if u64(off^) + 2 > u64(len(data)) {
		return
	}
	p := off^
	v = (u16(data[p]) << 8) | u16(data[p + 1])
	off^ = p + 2
	ok = true
	return
}

@(require_results)
read_i16be :: #force_inline proc "contextless" (data: []u8, off: ^u32) -> (v: i16, ok: bool) {
	u := read_u16be(data, off) or_return
	return i16(u), true
}

@(require_results)
read_i32be :: #force_inline proc "contextless" (data: []u8, off: ^u32) -> (v: i32, ok: bool) {
	if u64(off^) + 4 > u64(len(data)) {
		return
	}
	p := off^
	u := (u32(data[p]) << 24) | (u32(data[p + 1]) << 16) | (u32(data[p + 2]) << 8) | u32(data[p + 3])
	off^ = p + 4
	return i32(u), true
}

write_u16be :: #force_inline proc "contextless" (code: []u8, off: ^u32, v: u16) {
	p := off^
	code[p]     = u8(v >> 8)
	code[p + 1] = u8(v)
	off^ = p + 2
}

write_i16be :: #force_inline proc "contextless" (code: []u8, off: ^u32, v: i16) {
	write_u16be(code, off, u16(v))
}

write_i32be :: #force_inline proc "contextless" (code: []u8, off: ^u32, v: i32) {
	u := u32(v)
	p := off^
	code[p]     = u8(u >> 24)
	code[p + 1] = u8(u >> 16)
	code[p + 2] = u8(u >> 8)
	code[p + 3] = u8(u)
	off^ = p + 4
}
