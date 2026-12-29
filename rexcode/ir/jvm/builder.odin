package rexcode_jvm

import "base:runtime"

// =============================================================================
// SECTION: Builder  (constructing ir.Operations for a JVM method body)
// =============================================================================
//
// Mirrors `rexcode/ir/wasm/builder.odin`. Every JVM operation defines no SSA
// result (`Result{id = ID_NONE, type = TYPE_NONE}`).

@(require_results)
op_flags_for :: proc "contextless" (opcode: Opcode) -> Operation_Flags {
	e := ENCODING_TABLE[opcode]
	f: Operation_Flags
	f.control = e.flags.control
	f.memory  = e.flags.memory
	#partial switch opcode {
	case .IRETURN, .LRETURN, .FRETURN, .DRETURN, .ARETURN, .RETURN,
	     .ATHROW, .GOTO, .GOTO_W, .TABLESWITCH, .LOOKUPSWITCH, .RET:
		f.terminator = true
	}
	return f
}

@(require_results)
no_result :: #force_inline proc "contextless" () -> Result {
	return Result{id = ID_NONE, type = TYPE_NONE}
}

@(require_results)
operation :: #force_inline proc "contextless" (opcode: Opcode, operands: []Operand = nil) -> Operation {
	return Operation{
		opcode   = u16(opcode),
		operands = operands,
		result   = no_result(),
		flags    = op_flags_for(opcode),
	}
}

Builder :: struct {
	alloc: runtime.Allocator,
	ops:   [dynamic]Operation,
}

@(require_results)
builder_make :: proc(allocator := context.allocator) -> Builder {
	b: Builder
	b.alloc = allocator
	b.ops.allocator = allocator
	return b
}

@(require_results)
take_block :: proc(b: ^Builder, label: Id = ID_NONE) -> Block {
	blk := Block{id = label, ops = b.ops[:]}
	b.ops = nil
	b.ops.allocator = b.alloc
	return blk
}

@(require_results)
opbuf :: proc(b: ^Builder, ops: ..Operand) -> []Operand {
	if len(ops) == 0 {
		return nil
	}
	buf := make([]Operand, len(ops), b.alloc)
	copy(buf, ops)
	return buf
}

emit :: proc(b: ^Builder, opcode: Opcode, operands: ..Operand) {
	buf := opbuf(b, ..operands)
	if _, err := append(&b.ops, operation(opcode, buf)); err != nil {
		delete(buf, b.alloc)
	}
}

// -----------------------------------------------------------------------------
// Convenience emitters
// -----------------------------------------------------------------------------

emit_none :: proc(b: ^Builder, opcode: Opcode) { emit(b, opcode) }

emit_bipush :: proc(b: ^Builder, v: i8)  { emit(b, .BIPUSH, op_byte(v)) }
emit_sipush :: proc(b: ^Builder, v: i16) { emit(b, .SIPUSH, op_short(v)) }
emit_ldc    :: proc(b: ^Builder, cp: u8) { emit(b, .LDC, op_cp(u16(cp))) }
emit_cp     :: proc(b: ^Builder, opcode: Opcode, cp: u16) { emit(b, opcode, op_cp(cp)) }
emit_local  :: proc(b: ^Builder, opcode: Opcode, idx: u16, wide := false) {
	emit(b, opcode, op_local(idx, wide))
}
emit_iinc :: proc(b: ^Builder, idx: u16, delta: i16, wide := false) {
	emit(b, .IINC, op_local(idx, wide), wide ? op_wide_int(delta) : op_int(i64(delta)))
}
emit_branch :: proc(b: ^Builder, opcode: Opcode, offset: i32) {
	emit(b, opcode, op_branch(offset))
}
emit_newarray :: proc(b: ^Builder, atype: Array_Type) {
	emit(b, .NEWARRAY, op_atype(atype))
}
emit_invokeinterface :: proc(b: ^Builder, cp: u16, count: u8) {
	emit(b, .INVOKEINTERFACE, op_cp(cp), op_count(count))
}
emit_invokedynamic :: proc(b: ^Builder, cp: u16) {
	emit(b, .INVOKEDYNAMIC, op_cp(cp))
}
emit_multianewarray :: proc(b: ^Builder, cp: u16, dims: u8) {
	emit(b, .MULTIANEWARRAY, op_cp(cp), op_dimensions(dims))
}

// tableswitch operands: [default, low, high, offset_0, ..., offset_{high-low}]
emit_tableswitch :: proc(b: ^Builder, default_off: i32, low: i32, offsets: []i32) {
	buf := make([]Operand, 3 + len(offsets), b.alloc)
	high := low + i32(len(offsets)) - 1
	buf[0] = op_branch(default_off)
	buf[1] = op_switch_low(low)
	buf[2] = op_switch_high(high)
	for off, i in offsets {
		buf[3 + i] = op_branch(off)
	}
	if _, err := append(&b.ops, operation(.TABLESWITCH, buf)); err != nil {
		delete(buf, b.alloc)
	}
}

Lookup_Pair :: struct {
	match:  i32,
	offset: i32,
}

// lookupswitch operands: [default, match_0, offset_0, ...]
emit_lookupswitch :: proc(b: ^Builder, default_off: i32, pairs: []Lookup_Pair) {
	buf := make([]Operand, 1 + len(pairs) * 2, b.alloc)
	buf[0] = op_branch(default_off)
	for p, i in pairs {
		buf[1 + i * 2]     = op_switch_match(p.match)
		buf[1 + i * 2 + 1] = op_branch(p.offset)
	}
	if _, err := append(&b.ops, operation(.LOOKUPSWITCH, buf)); err != nil {
		delete(buf, b.alloc)
	}
}
