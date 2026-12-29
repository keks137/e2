package rexcode_jvm

// =============================================================================
// SECTION: Operands  (JVM bytecode immediates expressed as ir.Operand)
// =============================================================================
//
// Mapping of JVM instruction immediates onto `ir.Operand`:
//
//   bipush / sipush value         -> LIT_INT    (op_byte / op_short / op_int)
//   iinc delta                    -> LIT_INT    (op_int; FLAG_WIDE if widened)
//   constant-pool index           -> REF (.CONSTANT), aux = Index_Kind.CP
//   local variable index          -> REF (.VALUE),    aux = Index_Kind.LOCAL
//   branch offset (i16/i32 rel)   -> REF (.BLOCK),    aux = Index_Kind.BRANCH
//   newarray atype                -> ATTRIBUTE,       aux = Attr.ATYPE
//   invokeinterface count         -> ATTRIBUTE,       aux = Attr.INVOKE_COUNT
//   multianewarray dimensions     -> ATTRIBUTE,       aux = Attr.DIMENSIONS
//   tableswitch low / high        -> ATTRIBUTE,       aux = Attr.SWITCH_LOW / HIGH
//   lookupswitch match key        -> ATTRIBUTE,       aux = Attr.SWITCH_MATCH
//
// Multi-operand instructions:
//   iinc             -> [local, delta]
//   invokeinterface  -> [cp_index, count]
//   invokedynamic    -> [cp_index]
//   multianewarray   -> [cp_index, dimensions]
//   tableswitch      -> [default_offset, low, high, offset_0, ..., offset_{high-low}]
//   lookupswitch     -> [default_offset, match_0, offset_0, match_1, offset_1, ...]

Index_Kind :: enum u16 {
	NONE,
	LOCAL,  // local variable array index (u8, or u16 under `wide`)
	CP,     // run-time constant pool index (u8 for `ldc`, u16 otherwise)
	BRANCH, // signed PC-relative byte offset from opcode address
}

Attr :: enum u16 {
	NONE,
	ATYPE,        // newarray array type code (4..11)
	INVOKE_COUNT, // invokeinterface count byte (1..255)
	DIMENSIONS,   // multianewarray dimensions byte (1..255)
	SWITCH_LOW,   // tableswitch signed i32 low bound
	SWITCH_HIGH,  // tableswitch signed i32 high bound
	SWITCH_MATCH, // lookupswitch signed i32 match key
}

// `ir.Operand.flags` bits.
FLAG_WIDE     :: u32(1 << 0) // emit with explicit 0xC4 `wide` prefix
FLAG_SYMBOLIC :: u32(1 << 1) // emit a Relocation for this constant-pool ref

// -----------------------------------------------------------------------------
// Constructors
// -----------------------------------------------------------------------------

@(require_results) op_byte  :: #force_inline proc "contextless" (v: i8)  -> Operand { return op_int(i64(v)) }
@(require_results) op_short :: #force_inline proc "contextless" (v: i16) -> Operand { return op_int(i64(v)) }

@(require_results)
op_cp :: #force_inline proc "contextless" (index: u16, symbolic := false) -> Operand {
	o := Operand{
		kind  = .REF,
		space = .CONSTANT,
		imm   = i64(index),
		aux   = u16(Index_Kind.CP),
	}
	if symbolic {
		o.flags |= FLAG_SYMBOLIC
	}
	return o
}

@(require_results)
op_cp_sym :: #force_inline proc "contextless" (label_id: u32) -> Operand {
	return Operand{
		kind  = .REF,
		space = .CONSTANT,
		imm   = i64(label_id),
		aux   = u16(Index_Kind.CP),
		flags = FLAG_SYMBOLIC,
	}
}

@(require_results)
op_local :: #force_inline proc "contextless" (index: u16, wide := false) -> Operand {
	o := Operand{
		kind  = .REF,
		space = .VALUE,
		imm   = i64(index),
		aux   = u16(Index_Kind.LOCAL),
	}
	if wide {
		o.flags |= FLAG_WIDE
	}
	return o
}

@(require_results)
op_wide_local :: #force_inline proc "contextless" (index: u16) -> Operand {
	return op_local(index, wide = true)
}

@(require_results)
op_wide_int :: #force_inline proc "contextless" (v: i16) -> Operand {
	return Operand{
		kind  = .LIT_INT,
		imm   = i64(v),
		flags = FLAG_WIDE,
	}
}

@(require_results)
op_branch :: #force_inline proc "contextless" (offset: i32) -> Operand {
	return Operand{
		kind  = .REF,
		space = .BLOCK,
		imm   = i64(offset),
		aux   = u16(Index_Kind.BRANCH),
	}
}

@(require_results)
op_atype :: #force_inline proc "contextless" (atype: Array_Type) -> Operand {
	return Operand{
		kind = .ATTRIBUTE,
		imm  = i64(atype),
		aux  = u16(Attr.ATYPE),
	}
}

@(require_results)
op_count :: #force_inline proc "contextless" (count: u8) -> Operand {
	return Operand{
		kind = .ATTRIBUTE,
		imm  = i64(count),
		aux  = u16(Attr.INVOKE_COUNT),
	}
}

@(require_results)
op_dimensions :: #force_inline proc "contextless" (dims: u8) -> Operand {
	return Operand{
		kind = .ATTRIBUTE,
		imm  = i64(dims),
		aux  = u16(Attr.DIMENSIONS),
	}
}

@(require_results)
op_switch_low :: #force_inline proc "contextless" (low: i32) -> Operand {
	return Operand{
		kind = .ATTRIBUTE,
		imm  = i64(low),
		aux  = u16(Attr.SWITCH_LOW),
	}
}

@(require_results)
op_switch_high :: #force_inline proc "contextless" (high: i32) -> Operand {
	return Operand{
		kind = .ATTRIBUTE,
		imm  = i64(high),
		aux  = u16(Attr.SWITCH_HIGH),
	}
}

@(require_results)
op_switch_match :: #force_inline proc "contextless" (match: i32) -> Operand {
	return Operand{
		kind = .ATTRIBUTE,
		imm  = i64(match),
		aux  = u16(Attr.SWITCH_MATCH),
	}
}

// -----------------------------------------------------------------------------
// Accessors
// -----------------------------------------------------------------------------

@(require_results) operand_index         :: #force_inline proc "contextless" (o: Operand) -> u32        { return u32(o.imm) }
@(require_results) operand_index_kind    :: #force_inline proc "contextless" (o: Operand) -> Index_Kind { return Index_Kind(o.aux) }
@(require_results) operand_attr          :: #force_inline proc "contextless" (o: Operand) -> Attr       { return Attr(o.aux) }
@(require_results) operand_wide          :: #force_inline proc "contextless" (o: Operand) -> bool       { return o.flags & FLAG_WIDE != 0 }
@(require_results) operand_symbolic      :: #force_inline proc "contextless" (o: Operand) -> bool       { return o.flags & FLAG_SYMBOLIC != 0 }
@(require_results) operand_atype         :: #force_inline proc "contextless" (o: Operand) -> Array_Type { return Array_Type(u8(o.imm)) }
@(require_results) operand_branch_offset :: #force_inline proc "contextless" (o: Operand) -> i32        { return i32(o.imm) }
