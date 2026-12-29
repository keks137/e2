package rexcode_jvm

// =============================================================================
// SECTION: Encoder  (ir.Module / Operations -> JVM bytecode stream)
// =============================================================================
//
// Single forward pass over big-endian JVM bytecode (JVMS Chapter 6).
// Emits the 0xC4 `wide` prefix automatically when a local index exceeds 255 or
// an `iinc` delta falls outside [-128, 127], and preserves explicit `FLAG_WIDE`
// on operands for byte-exact round-tripping. `tableswitch` and `lookupswitch`
// receive 0..3 zero padding bytes based on `pc` so their 32-bit `default` field
// is 4-byte aligned relative to the start of the method's bytecode.

@(require_results)
encode_max_code_size :: #force_inline proc "contextless" (n: int) -> int {
	// Worst case per fixed-size op is `wide iinc` (6 bytes).
	// `tableswitch` and `lookupswitch` are unbounded in their target counts;
	// callers encoding switches should size with `encoded_ops_size`.
	return n * 6
}

@(require_results)
encode_max_relocation_count :: #force_inline proc "contextless" (n: int) -> int {
	return n
}

@(require_results)
encoded_ops_size :: proc "contextless" (ops: []Operation) -> u32 {
	pc: u32
	for &op in ops {
		opcode := Opcode(op.opcode)
		if opcode == .INVALID || op.opcode > u16(max(Opcode)) {
			continue
		}
		pc += encoded_size(&op, encoding_form(opcode), pc)
	}
	return pc
}

// encode: serialize all functions in `m` sequentially into `code`. Each
// function's bytecode starts at relative pc=0 for switch alignment, and any
// emitted relocation offsets are shifted into `code`'s coordinate space.
encode :: proc(
	m:      Module,
	code:   []u8,
	relocs: ^[dynamic]Relocation,
	errors: ^[dynamic]Error,
) -> (byte_count: u32, ok: bool) {
	errors_start := u32(len(errors))
	for fn in m.base.functions {
		base_off := byte_count
		relocs_start := len(relocs)
		func_pc: u32
		op_idx: u16
		for blk in fn.blocks {
			for &op in blk.ops {
				if u64(base_off) + u64(func_pc) > u64(len(code)) {
					append(errors, Error{location = u32(op_idx), code = .BUFFER_OVERFLOW})
					return byte_count, false
				}
				n := encode_operation(&op, func_pc, op_idx, code[base_off:], relocs, errors) or_return
				func_pc += n
				op_idx += 1
			}
		}
		if base_off != 0 {
			for i in relocs_start ..< len(relocs) {
				relocs[i].offset += base_off
			}
		}
		byte_count += func_pc
	}
	ok = u32(len(errors)) == errors_start
	return
}

encode_ops :: proc(
	ops:    []Operation,
	code:   []u8,
	relocs: ^[dynamic]Relocation,
	errors: ^[dynamic]Error,
) -> (byte_count: u32, ok: bool) {
	errors_start := u32(len(errors))
	for &op, i in ops {
		n := encode_operation(&op, byte_count, u16(i), code, relocs, errors) or_return
		byte_count += n
	}
	ok = u32(len(errors)) == errors_start
	return
}

encode_operation :: proc(
	op:       ^Operation,
	pc:       u32,
	op_index: u16,
	code:     []u8,
	relocs:   ^[dynamic]Relocation,
	errors:   ^[dynamic]Error,
) -> (size: u32, ok: bool) {
	opcode := Opcode(op.opcode)
	if opcode == .INVALID || op.opcode > u16(max(Opcode)) || opcode == .WIDE {
		append(errors, Error{location = u32(op_index), code = .INVALID_OPCODE})
		return
	}
	form := encoding_form(opcode)

	if err_code := check_operands(op, form); err_code != .NONE {
		append(errors, Error{location = u32(op_index), code = err_code})
		return
	}

	need := encoded_size(op, form, pc)
	if u64(pc) + u64(need) > u64(len(code)) {
		append(errors, Error{location = u32(op_index), code = .BUFFER_OVERFLOW})
		return
	}

	off := pc
	switch form.imm {
	case .NONE:
		code[off] = form.opcode
		off += 1

	case .I8:
		code[off] = form.opcode
		off += 1
		code[off] = u8(i8(op.operands[0].imm))
		off += 1

	case .I16:
		code[off] = form.opcode
		off += 1
		write_i16be(code, &off, i16(op.operands[0].imm))

	case .U8_CP:
		code[off] = form.opcode
		off += 1
		o := op.operands[0]
		if operand_symbolic(o) {
			append(relocs, Relocation{
				offset   = off,
				label_id = u32(o.imm),
				type     = .CP_INDEX_U8,
				size     = 1,
				inst_idx = op_index,
			})
			code[off] = 0
		} else {
			code[off] = u8(o.imm)
		}
		off += 1

	case .U16_CP:
		code[off] = form.opcode
		off += 1
		emit_cp16(code, &off, op.operands[0], op_index, relocs)

	case .U8_LOCAL:
		o := op.operands[0]
		if is_local_wide(o) {
			code[off] = PREFIX_WIDE
			off += 1
			code[off] = form.opcode
			off += 1
			write_u16be(code, &off, u16(o.imm))
		} else {
			code[off] = form.opcode
			off += 1
			code[off] = u8(o.imm)
			off += 1
		}

	case .IINC:
		o_idx := op.operands[0]
		o_val := op.operands[1]
		if is_iinc_wide(o_idx, o_val) {
			code[off] = PREFIX_WIDE
			off += 1
			code[off] = form.opcode
			off += 1
			write_u16be(code, &off, u16(o_idx.imm))
			write_i16be(code, &off, i16(o_val.imm))
		} else {
			code[off] = form.opcode
			off += 1
			code[off] = u8(o_idx.imm)
			off += 1
			code[off] = u8(i8(o_val.imm))
			off += 1
		}

	case .BRANCH16:
		code[off] = form.opcode
		off += 1
		write_i16be(code, &off, i16(op.operands[0].imm))

	case .BRANCH32:
		code[off] = form.opcode
		off += 1
		write_i32be(code, &off, i32(op.operands[0].imm))

	case .ATYPE:
		code[off] = form.opcode
		off += 1
		code[off] = u8(op.operands[0].imm)
		off += 1

	case .INVOKEINTERFACE:
		code[off] = form.opcode
		off += 1
		emit_cp16(code, &off, op.operands[0], op_index, relocs)
		code[off] = u8(op.operands[1].imm)
		code[off + 1] = 0
		off += 2

	case .INVOKEDYNAMIC:
		code[off] = form.opcode
		off += 1
		emit_cp16(code, &off, op.operands[0], op_index, relocs)
		code[off] = 0
		code[off + 1] = 0
		off += 2

	case .MULTIANEWARRAY:
		code[off] = form.opcode
		off += 1
		emit_cp16(code, &off, op.operands[0], op_index, relocs)
		code[off] = u8(op.operands[1].imm)
		off += 1

	case .TABLESWITCH:
		code[off] = form.opcode
		off += 1
		pad := switch_pad_len(pc)
		for _ in 0 ..< pad {
			code[off] = 0
			off += 1
		}
		write_i32be(code, &off, i32(op.operands[0].imm)) // default
		write_i32be(code, &off, i32(op.operands[1].imm)) // low
		write_i32be(code, &off, i32(op.operands[2].imm)) // high
		for t in op.operands[3:] {
			write_i32be(code, &off, i32(t.imm))
		}

	case .LOOKUPSWITCH:
		code[off] = form.opcode
		off += 1
		pad := switch_pad_len(pc)
		for _ in 0 ..< pad {
			code[off] = 0
			off += 1
		}
		write_i32be(code, &off, i32(op.operands[0].imm)) // default
		pairs := op.operands[1:]
		npairs := i32(len(pairs) / 2)
		write_i32be(code, &off, npairs)
		for p in pairs {
			write_i32be(code, &off, i32(p.imm))
		}
	}

	size = off - pc
	ok = true
	return
}

// -----------------------------------------------------------------------------
// Helpers
// -----------------------------------------------------------------------------

@(private="file")
emit_cp16 :: #force_inline proc(code: []u8, off: ^u32, o: Operand, op_index: u16, relocs: ^[dynamic]Relocation) {
	if operand_symbolic(o) {
		append(relocs, Relocation{
			offset   = off^,
			label_id = u32(o.imm),
			type     = .CP_INDEX_U16,
			size     = 2,
			inst_idx = op_index,
		})
		write_u16be(code, off, 0)
	} else {
		write_u16be(code, off, u16(o.imm))
	}
}

@(private="file", require_results)
is_local_wide :: #force_inline proc "contextless" (o: Operand) -> bool {
	return operand_wide(o) || o.imm > 255
}

@(private="file", require_results)
is_iinc_wide :: #force_inline proc "contextless" (o_idx, o_val: Operand) -> bool {
	return operand_wide(o_idx) || operand_wide(o_val) || o_idx.imm > 255 || o_val.imm < -128 || o_val.imm > 127
}

@(require_results)
encoded_size :: proc "contextless" (op: ^Operation, form: ^Encoding, pc: u32) -> u32 {
	switch form.imm {
	case .NONE:            return 1
	case .I8, .U8_CP, .ATYPE: return 2
	case .I16, .U16_CP, .BRANCH16: return 3
	case .U8_LOCAL:
		if len(op.operands) >= 1 && is_local_wide(op.operands[0]) {
			return 4
		}
		return 2
	case .IINC:
		if len(op.operands) >= 2 && is_iinc_wide(op.operands[0], op.operands[1]) {
			return 6
		}
		return 3
	case .BRANCH32:        return 5
	case .INVOKEINTERFACE: return 5
	case .INVOKEDYNAMIC:   return 5
	case .MULTIANEWARRAY:  return 4
	case .TABLESWITCH:
		return 1 + switch_pad_len(pc) + 12 + u32(max(0, len(op.operands) - 3)) * 4
	case .LOOKUPSWITCH:
		return 1 + switch_pad_len(pc) + 8 + u32(max(0, len(op.operands) - 1)) * 4
	}
	return 0
}

@(private="file", require_results)
check_operands :: proc "contextless" (op: ^Operation, form: ^Encoding) -> Error_Code {
	n := len(op.operands)
	switch form.imm {
	case .NONE:
		if n != 0 { return .OPERAND_MISMATCH }

	case .I8:
		if n != 1 { return .OPERAND_MISMATCH }
		if op.operands[0].imm < i64(min(i8)) || op.operands[0].imm > i64(max(i8)) {
			return .IMMEDIATE_OUT_OF_RANGE
		}

	case .I16:
		if n != 1 { return .OPERAND_MISMATCH }
		if op.operands[0].imm < i64(min(i16)) || op.operands[0].imm > i64(max(i16)) {
			return .IMMEDIATE_OUT_OF_RANGE
		}

	case .U8_CP:
		if n != 1 { return .OPERAND_MISMATCH }
		o := op.operands[0]
		if !operand_symbolic(o) && (o.imm < 0 || o.imm > i64(max(u8))) {
			return .IMMEDIATE_OUT_OF_RANGE
		}

	case .U16_CP, .INVOKEDYNAMIC:
		if n != 1 { return .OPERAND_MISMATCH }
		o := op.operands[0]
		if !operand_symbolic(o) && (o.imm < 0 || o.imm > i64(max(u16))) {
			return .IMMEDIATE_OUT_OF_RANGE
		}

	case .U8_LOCAL:
		if n != 1 { return .OPERAND_MISMATCH }
		if op.operands[0].imm < 0 || op.operands[0].imm > i64(max(u16)) {
			return .IMMEDIATE_OUT_OF_RANGE
		}

	case .IINC:
		if n != 2 { return .OPERAND_MISMATCH }
		idx := op.operands[0].imm
		val := op.operands[1].imm
		if idx < 0 || idx > i64(max(u16)) || val < i64(min(i16)) || val > i64(max(i16)) {
			return .IMMEDIATE_OUT_OF_RANGE
		}

	case .BRANCH16:
		if n != 1 { return .OPERAND_MISMATCH }
		if op.operands[0].imm < i64(min(i16)) || op.operands[0].imm > i64(max(i16)) {
			return .IMMEDIATE_OUT_OF_RANGE
		}

	case .BRANCH32:
		if n != 1 { return .OPERAND_MISMATCH }
		if op.operands[0].imm < i64(min(i32)) || op.operands[0].imm > i64(max(i32)) {
			return .IMMEDIATE_OUT_OF_RANGE
		}

	case .ATYPE:
		if n != 1 { return .OPERAND_MISMATCH }
		v := op.operands[0].imm
		if v < i64(Array_Type.T_BOOLEAN) || v > i64(Array_Type.T_LONG) {
			return .IMMEDIATE_OUT_OF_RANGE
		}

	case .INVOKEINTERFACE, .MULTIANEWARRAY:
		if n != 2 { return .OPERAND_MISMATCH }
		o_cp := op.operands[0]
		if !operand_symbolic(o_cp) && (o_cp.imm < 0 || o_cp.imm > i64(max(u16))) {
			return .IMMEDIATE_OUT_OF_RANGE
		}
		v := op.operands[1].imm
		if v < 1 || v > i64(max(u8)) {
			return .IMMEDIATE_OUT_OF_RANGE
		}

	case .TABLESWITCH:
		if n < 3 { return .OPERAND_MISMATCH }
		for o in op.operands {
			if o.imm < i64(min(i32)) || o.imm > i64(max(i32)) {
				return .IMMEDIATE_OUT_OF_RANGE
			}
		}
		low := op.operands[1].imm
		high := op.operands[2].imm
		if low > high {
			return .IMMEDIATE_OUT_OF_RANGE
		}
		expected := u64(high - low + 1)
		if expected != u64(n - 3) {
			return .OPERAND_MISMATCH
		}

	case .LOOKUPSWITCH:
		if n < 1 || (n - 1) % 2 != 0 { return .OPERAND_MISMATCH }
		for o in op.operands {
			if o.imm < i64(min(i32)) || o.imm > i64(max(i32)) {
				return .IMMEDIATE_OUT_OF_RANGE
			}
		}
		pairs := op.operands[1:]
		for i := 2; i < len(pairs); i += 2 {
			if pairs[i].imm <= pairs[i - 2].imm {
				return .IMMEDIATE_OUT_OF_RANGE
			}
		}
	}
	return .NONE
}
