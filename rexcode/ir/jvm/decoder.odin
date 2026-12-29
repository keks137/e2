package rexcode_jvm

import "base:runtime"

// =============================================================================
// SECTION: Decoder  (JVM bytecode stream -> ir.Operations / Module)
// =============================================================================
//
// Single forward pass over a big-endian JVM bytecode stream (JVMS Chapter 6).
// Each step dispatches O(1) through `DECODE_MAIN[b0]`, handles the 0xC4 `wide`
// prefix inline (preserving `FLAG_WIDE` on operands so decode -> encode is
// byte-exact), and respects exact `pc` for `tableswitch`/`lookupswitch` 4-byte
// alignment padding.

decode :: proc(
	data:      []u8,
	m:         ^Module,
	errors:    ^[dynamic]Error,
	allocator := context.allocator,
) -> (byte_count: u32, ok: bool) {
	ops: []Operation
	ops, byte_count, ok = decode_ops(data, nil, errors, allocator)

	blocks := make([]Block, 1, allocator)
	blocks[0] = Block{id = ID_NONE, ops = ops}
	funcs := make([]Function, 1, allocator)
	funcs[0] = Function{blocks = blocks, signature = TYPE_NONE}

	m.base.dataflow  = .STACK
	m.base.functions = funcs
	return
}

decode_ops :: proc(
	data:      []u8,
	relocs:    []Relocation,
	errors:    ^[dynamic]Error,
	allocator := context.allocator,
) -> (ops: []Operation, byte_count: u32, ok: bool) {
	errors_start := u32(len(errors))
	acc := make([dynamic]Operation, allocator)
	n := u32(len(data))

	for byte_count < n {
		op, next, dok := decode_one(data, relocs, byte_count, allocator)
		if !dok {
			append(errors, Error{location = byte_count, code = .INVALID_OPCODE})
			if _, err := append(&acc, operation(.INVALID)); err != nil {
				append(errors, Error{location = byte_count, code = .MALFORMED_MODULE})
				break
			}
			byte_count += 1
			continue
		}
		if _, err := append(&acc, op); err != nil {
			delete(op.operands, allocator)
			append(errors, Error{location = byte_count, code = .MALFORMED_MODULE})
			break
		}
		byte_count = next
	}

	ops = acc[:]
	ok = u32(len(errors)) == errors_start
	return
}

@(require_results)
decode_one :: proc(
	data:      []u8,
	relocs:    []Relocation,
	pc:        u32,
	allocator: runtime.Allocator,
) -> (op: Operation, next: u32, ok: bool) {
	next = pc
	off := pc
	if off >= u32(len(data)) {
		return
	}

	b0 := data[off]
	off += 1

	is_wide := false
	if b0 == PREFIX_WIDE {
		is_wide = true
		sub_b := read_u8(data, &off) or_return
		b0 = sub_b
	}

	m := DECODE_MAIN[b0]
	if m == .INVALID {
		return
	}
	form := encoding_form(m)
	if is_wide && !form.flags.wide_ok {
		return
	}

	operands := make([dynamic]Operand, allocator)
	defer if !ok {
		delete(operands)
	}

	switch form.imm {
	case .NONE:
		if m == .WIDE {
			return
		}

	case .I8:
		v := read_i8(data, &off) or_return
		if reserve(&operands, 1) != nil { return }
		append(&operands, op_byte(v))

	case .I16:
		v := read_i16be(data, &off) or_return
		if reserve(&operands, 1) != nil { return }
		append(&operands, op_short(v))

	case .U8_CP:
		field_off := off
		v := read_u8(data, &off) or_return
		if reserve(&operands, 1) != nil { return }
		append(&operands, decode_cp_operand(relocs, field_off, u16(v)))

	case .U16_CP:
		field_off := off
		v := read_u16be(data, &off) or_return
		if reserve(&operands, 1) != nil { return }
		append(&operands, decode_cp_operand(relocs, field_off, v))

	case .U8_LOCAL:
		if reserve(&operands, 1) != nil { return }
		if is_wide {
			idx := read_u16be(data, &off) or_return
			append(&operands, op_wide_local(idx))
		} else {
			idx := read_u8(data, &off) or_return
			append(&operands, op_local(u16(idx)))
		}

	case .IINC:
		if reserve(&operands, 2) != nil { return }
		if is_wide {
			idx := read_u16be(data, &off) or_return
			delta := read_i16be(data, &off) or_return
			append(&operands, op_wide_local(idx))
			append(&operands, op_wide_int(delta))
		} else {
			idx := read_u8(data, &off) or_return
			delta := read_i8(data, &off) or_return
			append(&operands, op_local(u16(idx)))
			append(&operands, op_int(i64(delta)))
		}

	case .BRANCH16:
		delta := read_i16be(data, &off) or_return
		if reserve(&operands, 1) != nil { return }
		append(&operands, op_branch(i32(delta)))

	case .BRANCH32:
		delta := read_i32be(data, &off) or_return
		if reserve(&operands, 1) != nil { return }
		append(&operands, op_branch(delta))

	case .ATYPE:
		at := read_u8(data, &off) or_return
		if !array_type_valid(at) {
			return
		}
		if reserve(&operands, 1) != nil { return }
		append(&operands, op_atype(Array_Type(at)))

	case .INVOKEINTERFACE:
		field_off := off
		cp := read_u16be(data, &off) or_return
		count := read_u8(data, &off) or_return
		zero := read_u8(data, &off) or_return
		if count == 0 || zero != 0 {
			return
		}
		if reserve(&operands, 2) != nil { return }
		append(&operands, decode_cp_operand(relocs, field_off, cp))
		append(&operands, op_count(count))

	case .INVOKEDYNAMIC:
		field_off := off
		cp := read_u16be(data, &off) or_return
		z0 := read_u8(data, &off) or_return
		z1 := read_u8(data, &off) or_return
		if z0 != 0 || z1 != 0 {
			return
		}
		if reserve(&operands, 1) != nil { return }
		append(&operands, decode_cp_operand(relocs, field_off, cp))

	case .MULTIANEWARRAY:
		field_off := off
		cp := read_u16be(data, &off) or_return
		dims := read_u8(data, &off) or_return
		if dims == 0 {
			return
		}
		if reserve(&operands, 2) != nil { return }
		append(&operands, decode_cp_operand(relocs, field_off, cp))
		append(&operands, op_dimensions(dims))

	case .TABLESWITCH:
		pad := switch_pad_len(pc)
		if u64(off) + u64(pad) > u64(len(data)) {
			return
		}
		off += pad
		def := read_i32be(data, &off) or_return
		low := read_i32be(data, &off) or_return
		high := read_i32be(data, &off) or_return
		if low > high {
			return
		}
		count := u64(i64(high) - i64(low) + 1)
		rem := u64(len(data)) - u64(off)
		if count > rem / 4 {
			return
		}
		if reserve(&operands, 3 + int(count)) != nil { return }
		append(&operands, op_branch(def))
		append(&operands, op_switch_low(low))
		append(&operands, op_switch_high(high))
		for _ in 0 ..< count {
			target := read_i32be(data, &off) or_return
			append(&operands, op_branch(target))
		}

	case .LOOKUPSWITCH:
		pad := switch_pad_len(pc)
		if u64(off) + u64(pad) > u64(len(data)) {
			return
		}
		off += pad
		def := read_i32be(data, &off) or_return
		npairs := read_i32be(data, &off) or_return
		if npairs < 0 {
			return
		}
		rem := u64(len(data)) - u64(off)
		if u64(npairs) > rem / 8 {
			return
		}
		if reserve(&operands, 1 + int(npairs) * 2) != nil { return }
		append(&operands, op_branch(def))
		prev_match: i32
		for i in 0 ..< npairs {
			match := read_i32be(data, &off) or_return
			if i > 0 && match <= prev_match {
				return
			}
			prev_match = match
			target := read_i32be(data, &off) or_return
			append(&operands, op_switch_match(match))
			append(&operands, op_branch(target))
		}
	}

	op = operation(m, operands[:])
	next = off
	ok = true
	return
}

@(private="file", require_results)
decode_cp_operand :: #force_inline proc "contextless" (relocs: []Relocation, field_off: u32, raw: u16) -> Operand {
	if label_id, found := reloc_label_at(relocs, field_off); found {
		return op_cp_sym(label_id)
	}
	return op_cp(raw)
}

@(private="file", require_results)
reloc_label_at :: #force_inline proc "contextless" (relocs: []Relocation, offset: u32) -> (label_id: u32, found: bool) {
	for r in relocs {
		if r.offset == offset {
			return r.label_id, true
		}
	}
	return
}
