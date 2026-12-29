// rexcode/ir/jvm -- the Java Virtual Machine bytecode representation.
//
// JVM bytecode (JVMS Chapter 6) is a big-endian stack bytecode: a single-byte
// opcode stream (plus the 0xC4 `wide` prefix for 16-bit local indices and iinc
// deltas) over an implicit operand stack and local variable array, referencing
// types/fields/methods/constants through the class file's constant pool.
//
// On the two axes that sort the IR family (docs/ir_design.md §2) it is
// **table-driven** on encoding -- a static `opcode -> immediate-layout` table
// -- and **STACK** on dataflow, sibling to `rexcode/ir/wasm`.
package rexcode_jvm

import "core:rexcode/ir"

// =============================================================================
// SECTION: Re-exported shared vocabulary (the IR naming contract, ir_design §4)
// =============================================================================

Function        :: ir.Function
Block           :: ir.Block
Global          :: ir.Global
Operation       :: ir.Operation
Operation_Flags :: ir.Operation_Flags
Operand         :: ir.Operand
Operand_Kind    :: ir.Operand_Kind
Result          :: ir.Result
Type            :: ir.Type
Type_Ref        :: ir.Type_Ref
Type_Kind       :: ir.Type_Kind
Id              :: ir.Id
Ref             :: ir.Ref
Ref_Space       :: ir.Ref_Space
Symbol_Table    :: ir.Symbol_Table
Dataflow        :: ir.Dataflow
Error           :: ir.Error
Error_Code      :: ir.Error_Code
Token           :: ir.Token
Token_Kind      :: ir.Token_Kind
Print_Options   :: ir.Print_Options
Print_Result    :: ir.Print_Result

ID_NONE   :: ir.ID_NONE
TYPE_NONE :: ir.TYPE_NONE
DEFAULT_PRINT_OPTIONS :: ir.DEFAULT_PRINT_OPTIONS

print_hex     :: ir.print_hex
print_decimal :: ir.print_decimal

op_int       :: ir.op_int
op_float     :: ir.op_float
op_type      :: ir.op_type
op_ref       :: ir.op_ref
op_value     :: ir.op_value
op_block     :: ir.op_block
operand_id   :: ir.operand_id
operand_type :: ir.operand_type
ref          :: ir.ref

type_void    :: ir.type_void
type_bool    :: ir.type_bool
type_int     :: ir.type_int
type_float   :: ir.type_float
type_array   :: ir.type_array
type_vector  :: ir.type_vector
type_pointer :: ir.type_pointer

symbol_table_init    :: ir.symbol_table_init
symbol_table_destroy :: ir.symbol_table_destroy
symbol_define        :: ir.symbol_define
symbol_reserve       :: ir.symbol_reserve
symbol_lookup        :: ir.symbol_lookup

// =============================================================================
// SECTION: Physical format  (JVMS Chapter 6)
// =============================================================================

// ClassFile magic number (JVMS §4.1).
JVM_CLASS_MAGIC :: u32(0xCAFE_BABE)

// The `wide` prefix byte (JVMS §6.5.wide), extending local variable index
// (and `iinc` constant) from 8 bits to 16 bits.
PREFIX_WIDE :: u8(0xC4)

// Primitive array type codes for `newarray` (JVMS Table 6.5.newarray-A).
Array_Type :: enum u8 {
	T_BOOLEAN = 4,
	T_CHAR    = 5,
	T_FLOAT   = 6,
	T_DOUBLE  = 7,
	T_BYTE    = 8,
	T_SHORT   = 9,
	T_INT     = 10,
	T_LONG    = 11,
}

@(require_results)
array_type_valid :: #force_inline proc "contextless" (atype: u8) -> bool {
	return atype >= u8(Array_Type.T_BOOLEAN) && atype <= u8(Array_Type.T_LONG)
}

@(require_results)
array_type_name :: proc "contextless" (atype: Array_Type) -> string {
	switch atype {
	case .T_BOOLEAN: return "boolean"
	case .T_CHAR:    return "char"
	case .T_FLOAT:   return "float"
	case .T_DOUBLE:  return "double"
	case .T_BYTE:    return "byte"
	case .T_SHORT:   return "short"
	case .T_INT:     return "int"
	case .T_LONG:    return "long"
	}
	return "???"
}
