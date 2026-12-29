package rexcode_jvm

import "core:fmt"
import "core:strconv"
import "core:strings"

// =============================================================================
// SECTION: Printer  (ir.Module / Operations -> JVM bytecode text listing)
// =============================================================================
//
// Disassembles JVM bytecode operations into a `javap`-style listing:
//
//   bipush 69
//   invokestatic #7
//   wide iload 300
//   iinc 1, -2
//   newarray int
//   invokeinterface #12, 2
//   tableswitch { default: +16, 0: +20, 1: +24 }
//   lookupswitch { default: +16, 10: +20, 42: +24 }
//   return

print :: proc(m: Module, sb: ^strings.Builder, options: ^Print_Options = nil) {
	m := m
	opts := DEFAULT_PRINT_OPTIONS
	if options != nil { opts = options^ }

	for fn in m.base.functions {
		if fn.name != "" {
			strings.write_string(sb, "method ")
			strings.write_string(sb, fn.name)
			strings.write_string(sb, ":")
			strings.write_string(sb, opts.separator)
		}
		pc: u32
		for blk in fn.blocks {
			for &op in blk.ops {
				write_operation_at(sb, &op, pc, &opts, &m)
				strings.write_string(sb, opts.separator)
				opcode := Opcode(op.opcode)
				if opcode != .INVALID && op.opcode <= u16(max(Opcode)) {
					pc += encoded_size(&op, encoding_form(opcode), pc)
				}
			}
		}
	}
}

sbprint :: proc(sb: ^strings.Builder, ops: []Operation, options: ^Print_Options = nil) {
	opts := DEFAULT_PRINT_OPTIONS
	if options != nil { opts = options^ }
	pc: u32
	for &op in ops {
		write_operation_at(sb, &op, pc, &opts, nil)
		strings.write_string(sb, opts.separator)
		opcode := Opcode(op.opcode)
		if opcode != .INVALID && op.opcode <= u16(max(Opcode)) {
			pc += encoded_size(&op, encoding_form(opcode), pc)
		}
	}
}

@(require_results)
tprint :: proc(ops: []Operation, options: ^Print_Options = nil) -> string {
	sb := strings.builder_make(context.temp_allocator)
	sbprint(&sb, ops, options)
	return strings.to_string(sb)
}

@(require_results)
aprint :: proc(ops: []Operation, options: ^Print_Options = nil, allocator := context.allocator) -> string {
	sb := strings.builder_make(allocator)
	sbprint(&sb, ops, options)
	return strings.to_string(sb)
}

@(require_results)
mnemonic_to_string :: proc(op: Opcode, uppercase := false, allocator := context.temp_allocator) -> string {
	sb := strings.builder_make(allocator)
	write_mnemonic(&sb, op, uppercase)
	return strings.to_string(sb)
}

write_operation :: proc(sb: ^strings.Builder, op: ^Operation, opts: ^Print_Options, module: Maybe(^Module)) {
	write_operation_at(sb, op, 0, opts, module)
}

write_operation_at :: proc(sb: ^strings.Builder, op: ^Operation, pc: u32, opts: ^Print_Options, module: Maybe(^Module)) {
	_ = module
	strings.write_string(sb, opts.indent)
	if opts.show_offsets {
		print_decimal(sb, pc)
		strings.write_string(sb, ": ")
	}

	opcode := Opcode(op.opcode)
	if opcode == .INVALID || op.opcode > u16(max(Opcode)) {
		write_mnemonic(sb, .INVALID, opts.uppercase)
		return
	}
	form := encoding_form(opcode)

	if form.imm == .U8_LOCAL && len(op.operands) >= 1 && (operand_wide(op.operands[0]) || op.operands[0].imm > 255) {
		strings.write_string(sb, opts.uppercase ? "WIDE " : "wide ")
	} else if form.imm == .IINC && len(op.operands) >= 2 && (operand_wide(op.operands[0]) || operand_wide(op.operands[1]) || op.operands[0].imm > 255 || op.operands[1].imm < -128 || op.operands[1].imm > 127) {
		strings.write_string(sb, opts.uppercase ? "WIDE " : "wide ")
	}

	write_mnemonic(sb, opcode, opts.uppercase)

	switch form.imm {
	case .NONE:
		// nothing

	case .I8, .I16:
		if len(op.operands) >= 1 {
			strings.write_byte(sb, ' ')
			write_i64(sb, op.operands[0].imm)
		}

	case .U8_CP, .U16_CP, .INVOKEDYNAMIC:
		if len(op.operands) >= 1 {
			strings.write_byte(sb, ' ')
			write_cp(sb, op.operands[0])
		}

	case .U8_LOCAL:
		if len(op.operands) >= 1 {
			strings.write_byte(sb, ' ')
			write_i64(sb, op.operands[0].imm)
		}

	case .IINC:
		if len(op.operands) >= 2 {
			strings.write_byte(sb, ' ')
			write_i64(sb, op.operands[0].imm)
			strings.write_string(sb, ", ")
			write_i64(sb, op.operands[1].imm)
		}

	case .BRANCH16, .BRANCH32:
		if len(op.operands) >= 1 {
			strings.write_byte(sb, ' ')
			write_branch_target(sb, pc, i32(op.operands[0].imm), opts.show_offsets)
		}

	case .ATYPE:
		if len(op.operands) >= 1 {
			strings.write_byte(sb, ' ')
			strings.write_string(sb, array_type_name(operand_atype(op.operands[0])))
		}

	case .INVOKEINTERFACE, .MULTIANEWARRAY:
		if len(op.operands) >= 2 {
			strings.write_byte(sb, ' ')
			write_cp(sb, op.operands[0])
			strings.write_string(sb, ", ")
			write_i64(sb, op.operands[1].imm)
		}

	case .TABLESWITCH:
		if len(op.operands) >= 3 {
			strings.write_string(sb, " { default: ")
			write_branch_target(sb, pc, i32(op.operands[0].imm), opts.show_offsets)
			low := op.operands[1].imm
			for t, i in op.operands[3:] {
				strings.write_string(sb, ", ")
				write_i64(sb, low + i64(i))
				strings.write_string(sb, ": ")
				write_branch_target(sb, pc, i32(t.imm), opts.show_offsets)
			}
			strings.write_string(sb, " }")
		}

	case .LOOKUPSWITCH:
		if len(op.operands) >= 1 {
			strings.write_string(sb, " { default: ")
			write_branch_target(sb, pc, i32(op.operands[0].imm), opts.show_offsets)
			pairs := op.operands[1:]
			for i := 0; i + 1 < len(pairs); i += 2 {
				strings.write_string(sb, ", ")
				write_i64(sb, pairs[i].imm)
				strings.write_string(sb, ": ")
				write_branch_target(sb, pc, i32(pairs[i + 1].imm), opts.show_offsets)
			}
			strings.write_string(sb, " }")
		}
	}
}

@(private="file")
write_mnemonic :: proc(sb: ^strings.Builder, op: Opcode, uppercase: bool) {
	name := "invalid"
	if op <= max(Opcode) {
		name = MNEMONIC_NAMES[op]
	}
	if !uppercase {
		strings.write_string(sb, name)
		return
	}
	for i in 0 ..< len(name) {
		c := name[i]
		if c >= 'a' && c <= 'z' {
			c -= 32
		}
		strings.write_byte(sb, c)
	}
}

@(private="file")
write_cp :: proc(sb: ^strings.Builder, o: Operand) {
	strings.write_byte(sb, '#')
	write_i64(sb, o.imm)
}

@(private="file")
write_branch_target :: proc(sb: ^strings.Builder, pc: u32, delta: i32, absolute: bool) {
	if absolute {
		write_i64(sb, i64(pc) + i64(delta))
		return
	}
	if delta >= 0 {
		strings.write_byte(sb, '+')
	}
	write_i64(sb, i64(delta))
}

@(private="file")
write_i64 :: proc(sb: ^strings.Builder, v: i64) {
	buf: [24]u8
	strings.write_string(sb, strconv.write_int(buf[:], v, 10))
}

// =============================================================================
// SECTION: Error formatting (cold path -- keeps ir.Error at 8 bytes)
// =============================================================================

sbformat_error :: proc(sb: ^strings.Builder, err: Error, ops: []Operation) {
	if int(err.location) >= len(ops) {
		fmt.sbprintf(sb, "at %d: %v", err.location, err.code)
		return
	}
	op := &ops[err.location]
	opcode := Opcode(op.opcode)

	if err.code == .INVALID_OPCODE {
		if opcode == .WIDE {
			fmt.sbprintf(sb, "op #%d (wide): use FLAG_WIDE or a wide index/delta on the target instruction instead of a standalone wide op", err.location)
		} else {
			fmt.sbprintf(sb, "op #%d: invalid opcode %d", err.location, op.opcode)
		}
		return
	}
	if opcode == .INVALID || op.opcode > u16(max(Opcode)) {
		fmt.sbprintf(sb, "op #%d: %v (opcode %d)", err.location, err.code, op.opcode)
		return
	}

	form := encoding_form(opcode)
	name := MNEMONIC_NAMES[opcode]
	got := len(op.operands)

	#partial switch err.code {
	case .OPERAND_MISMATCH:
		switch form.imm {
		case .NONE:            fmt.sbprintf(sb, "op #%d (%s): expected 0 operands, got %d", err.location, name, got)
		case .I8:              fmt.sbprintf(sb, "op #%d (%s): expected 1 operand (i8), got %d", err.location, name, got)
		case .I16:             fmt.sbprintf(sb, "op #%d (%s): expected 1 operand (i16), got %d", err.location, name, got)
		case .U8_CP:           fmt.sbprintf(sb, "op #%d (%s): expected 1 operand (u8 constant-pool index), got %d", err.location, name, got)
		case .U16_CP, .INVOKEDYNAMIC:
			fmt.sbprintf(sb, "op #%d (%s): expected 1 operand (u16 constant-pool index), got %d", err.location, name, got)
		case .U8_LOCAL:        fmt.sbprintf(sb, "op #%d (%s): expected 1 operand (local index), got %d", err.location, name, got)
		case .IINC:            fmt.sbprintf(sb, "op #%d (%s): expected 2 operands (local index, delta), got %d", err.location, name, got)
		case .BRANCH16:        fmt.sbprintf(sb, "op #%d (%s): expected 1 operand (i16 branch offset), got %d", err.location, name, got)
		case .BRANCH32:        fmt.sbprintf(sb, "op #%d (%s): expected 1 operand (i32 branch offset), got %d", err.location, name, got)
		case .ATYPE:           fmt.sbprintf(sb, "op #%d (%s): expected 1 operand (array type 4..=11), got %d", err.location, name, got)
		case .INVOKEINTERFACE: fmt.sbprintf(sb, "op #%d (%s): expected 2 operands (u16 constant-pool index, count 1..=255), got %d", err.location, name, got)
		case .MULTIANEWARRAY:  fmt.sbprintf(sb, "op #%d (%s): expected 2 operands (u16 constant-pool index, dimensions 1..=255), got %d", err.location, name, got)
		case .TABLESWITCH:
			if got < 3 {
				fmt.sbprintf(sb, "op #%d (%s): expected at least 3 operands (default, low, high, offsets...), got %d", err.location, name, got)
			} else {
				low := op.operands[1].imm
				high := op.operands[2].imm
				if low <= high && high - low + 1 >= 0 {
					want := high - low + 1
					fmt.sbprintf(sb, "op #%d (%s): expected %d jump offset(s) for range [%d..=%d] (%d operands total), got %d", err.location, name, want, low, high, want + 3, got)
				} else {
					fmt.sbprintf(sb, "op #%d (%s): invalid operand count %d", err.location, name, got)
				}
			}
		case .LOOKUPSWITCH:
			fmt.sbprintf(sb, "op #%d (%s): expected default offset followed by match/offset pairs (odd operand count >= 1), got %d", err.location, name, got)
		}

	case .IMMEDIATE_OUT_OF_RANGE:
		switch form.imm {
		case .NONE:
			fmt.sbprintf(sb, "op #%d (%s): immediate out of range", err.location, name)
		case .I8:
			fmt.sbprintf(sb, "op #%d (%s): immediate %d out of range [-128..=127]", err.location, name, op.operands[0].imm)
		case .I16, .BRANCH16:
			fmt.sbprintf(sb, "op #%d (%s): immediate %d out of range [-32768..=32767]", err.location, name, op.operands[0].imm)
		case .BRANCH32:
			fmt.sbprintf(sb, "op #%d (%s): immediate %d out of range [i32]", err.location, name, op.operands[0].imm)
		case .U8_CP:
			fmt.sbprintf(sb, "op #%d (%s): constant-pool index %d out of range [0..=255]", err.location, name, op.operands[0].imm)
		case .U16_CP, .INVOKEDYNAMIC:
			fmt.sbprintf(sb, "op #%d (%s): constant-pool index %d out of range [0..=65535]", err.location, name, op.operands[0].imm)
		case .U8_LOCAL:
			fmt.sbprintf(sb, "op #%d (%s): local index %d out of range [0..=65535]", err.location, name, op.operands[0].imm)
		case .IINC:
			fmt.sbprintf(sb, "op #%d (%s): local index %d (0..=65535) or delta %d (-32768..=32767) out of range", err.location, name, op.operands[0].imm, op.operands[1].imm)
		case .ATYPE:
			fmt.sbprintf(sb, "op #%d (%s): array type %d out of range [4..=11]", err.location, name, op.operands[0].imm)
		case .INVOKEINTERFACE:
			fmt.sbprintf(sb, "op #%d (%s): cp index %d (0..=65535) or count %d (1..=255) out of range", err.location, name, op.operands[0].imm, op.operands[1].imm)
		case .MULTIANEWARRAY:
			fmt.sbprintf(sb, "op #%d (%s): cp index %d (0..=65535) or dimensions %d (1..=255) out of range", err.location, name, op.operands[0].imm, op.operands[1].imm)
		case .TABLESWITCH:
			if got >= 3 && op.operands[1].imm > op.operands[2].imm {
				fmt.sbprintf(sb, "op #%d (%s): low (%d) must be <= high (%d)", err.location, name, op.operands[1].imm, op.operands[2].imm)
			} else {
				fmt.sbprintf(sb, "op #%d (%s): operand value out of i32 range", err.location, name)
			}
		case .LOOKUPSWITCH:
			pairs := op.operands[1:]
			reported := false
			for i := 2; i < len(pairs); i += 2 {
				if pairs[i].imm <= pairs[i - 2].imm {
					fmt.sbprintf(sb, "op #%d (%s): match keys must be strictly increasing (%d <= %d)", err.location, name, pairs[i].imm, pairs[i - 2].imm)
					reported = true
					break
				}
			}
			if !reported {
				fmt.sbprintf(sb, "op #%d (%s): operand value out of i32 range", err.location, name)
			}
		}

	case:
		fmt.sbprintf(sb, "op #%d (%s): %v", err.location, name, err.code)
	}
}

@(require_results)
format_error :: proc(err: Error, ops: []Operation, allocator := context.allocator) -> string {
	sb := strings.builder_make(allocator)
	sbformat_error(&sb, err, ops)
	return strings.to_string(sb)
}

@(require_results)
tformat_error :: proc(err: Error, ops: []Operation) -> string {
	return format_error(err, ops, context.temp_allocator)
}
