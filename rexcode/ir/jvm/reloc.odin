package rexcode_jvm

// =============================================================================
// JVM BYTECODE RELOCATIONS
// =============================================================================
//
// Constant-pool index fixups emitted when an operand carries `FLAG_SYMBOLIC`.
// JVM branch offsets are PC-relative within a single method's `Code` attribute
// and are carried inline as `Index_Kind.BRANCH`.

Relocation_Type :: enum u8 {
	NONE = 0,
	CP_INDEX_U8,  // 1-byte constant-pool index (`ldc`)
	CP_INDEX_U16, // 2-byte big-endian constant-pool index
}

Relocation :: struct #packed {
	offset:   u32,             // byte offset of the relocatable field
	label_id: u32,             // symbol / target label id
	addend:   i32,
	type:     Relocation_Type,
	size:     u8,              // field width in bytes (1 or 2)
	inst_idx: u16,
}
#assert(size_of(Relocation) == 16)
