package rexcode_jvm_tests

import "core:slice"
import "core:strings"
import "core:testing"
import jvm ".."

@(private)
decode_one_op :: proc(bytes: []u8, pc: u32 = 0) -> (op: jvm.Operation, ok: bool) {
	next: u32
	op, next, ok = jvm.decode_one(bytes, nil, pc, context.temp_allocator)
	if ok && next != pc + u32(len(bytes)) {
		ok = false
	}
	return
}

@(private)
encode_one_op :: proc(op: jvm.Operation, pc: u32 = 0) -> (bytes: []u8, code: jvm.Error_Code) {
	op := op
	buf := make([]u8, pc + 256, context.temp_allocator)
	relocs := make([dynamic]jvm.Relocation, context.temp_allocator)
	errors := make([dynamic]jvm.Error, context.temp_allocator)
	n, ok := jvm.encode_operation(&op, pc, 0, buf, &relocs, &errors)
	if !ok {
		code = errors[0].code if len(errors) > 0 else .MALFORMED_MODULE
		return
	}
	return buf[pc : pc + n], .NONE
}

@(private)
op_text :: proc(op: jvm.Operation) -> string {
	op := op
	opts := jvm.DEFAULT_PRINT_OPTIONS
	opts.indent = ""
	sb := strings.builder_make(context.temp_allocator)
	jvm.write_operation(&sb, &op, &opts, nil)
	return strings.to_string(sb)
}

@(test)
test_tables_are_consistent :: proc(t: ^testing.T) {
	seen := 0
	for opc in jvm.Opcode {
		if opc == .INVALID {
			continue
		}
		e := jvm.ENCODING_TABLE[opc]
		testing.expectf(t, e.mnemonic == opc, "ENCODING_TABLE[%v].mnemonic = %v", opc, e.mnemonic)
		testing.expectf(t, jvm.DECODE_MAIN[e.opcode] == opc, "DECODE_MAIN[0x%02x] = %v, want %v", e.opcode, jvm.DECODE_MAIN[e.opcode], opc)
		testing.expectf(t, len(jvm.MNEMONIC_NAMES[opc]) > 0, "MNEMONIC_NAMES[%v] is empty", opc)
		seen += 1
	}
	testing.expectf(t, seen == 205, "expected 205 opcodes (202 + 3 reserved), got %d", seen)
}

@(test)
test_instructions_decode_print_and_reencode :: proc(t: ^testing.T) {
	Case :: struct {
		bytes: []u8,
		text:  string,
	}
	cases := [?]Case{
		{{0x00}, "nop"},
		{{0x01}, "aconst_null"},
		{{0x02}, "iconst_m1"},
		{{0x10, 0x45}, "bipush 69"},
		{{0x10, 0xFF}, "bipush -1"},
		{{0x11, 0xFE, 0xDC}, "sipush -292"},
		{{0x12, 0x05}, "ldc #5"},
		{{0x13, 0x01, 0x02}, "ldc_w #258"},
		{{0x14, 0x00, 0x0A}, "ldc2_w #10"},
		{{0x15, 0x07}, "iload 7"},
		{{0x2A}, "aload_0"},
		{{0x84, 0x01, 0xFE}, "iinc 1, -2"},
		{{0x99, 0x00, 0x0A}, "ifeq +10"},
		{{0xA7, 0xFF, 0xF6}, "goto -10"},
		{{0xB1}, "return"},
		{{0xB7, 0x00, 0x01}, "invokespecial #1"},
		{{0xB8, 0x00, 0x07}, "invokestatic #7"},
		{{0xB9, 0x00, 0x0C, 0x02, 0x00}, "invokeinterface #12, 2"},
		{{0xBA, 0x00, 0x10, 0x00, 0x00}, "invokedynamic #16"},
		{{0xBC, 0x0A}, "newarray int"},
		{{0xBC, 0x04}, "newarray boolean"},
		{{0xBC, 0x0B}, "newarray long"},
		{{0xC4, 0x15, 0x01, 0x2C}, "wide iload 300"},
		{{0xC4, 0x19, 0x00, 0x02}, "wide aload 2"},
		{{0xC4, 0x84, 0x01, 0x00, 0xFE, 0xDC}, "wide iinc 256, -292"},
		{{0xC5, 0x00, 0x04, 0x03}, "multianewarray #4, 3"},
		{{0xC8, 0x00, 0x01, 0x00, 0x00}, "goto_w +65536"},
		{{0xCA}, "breakpoint"},
		{{0xFE}, "impdep1"},
		{{0xFF}, "impdep2"},
	}
	for c in cases {
		op, ok := decode_one_op(c.bytes)
		if !testing.expectf(t, ok, "% x does not decode", c.bytes) {
			continue
		}
		text := op_text(op)
		testing.expectf(t, text == c.text, "% x prints %q, want %q", c.bytes, text, c.text)
		again, code := encode_one_op(op)
		testing.expectf(t, code == .NONE && slice.equal(again, c.bytes), "% x re-encodes as % x (%v)", c.bytes, again, code)
	}
}

@(test)
test_hello_class_bytecode_stream :: proc(t: ^testing.T) {
	// Main method from Hello.class: bipush 69; invokestatic #7; return
	code := []u8{0x10, 0x45, 0xB8, 0x00, 0x07, 0xB1}
	m: jvm.Module
	errors := make([dynamic]jvm.Error, context.temp_allocator)
	n, ok := jvm.decode(code, &m, &errors, context.temp_allocator)
	testing.expect(t, ok && n == u32(len(code)))
	testing.expect(t, m.base.dataflow == .STACK)
	testing.expect(t, len(m.base.functions) == 1 && len(m.base.functions[0].blocks[0].ops) == 3)

	out := make([]u8, len(code), context.temp_allocator)
	relocs := make([dynamic]jvm.Relocation, context.temp_allocator)
	en, eok := jvm.encode(m, out, &relocs, &errors)
	testing.expect(t, eok && en == u32(len(code)) && slice.equal(out, code))

	opts := jvm.DEFAULT_PRINT_OPTIONS
	opts.indent = ""
	sb := strings.builder_make(context.temp_allocator)
	jvm.print(m, &sb, &opts)
	testing.expect_value(t, strings.to_string(sb), "bipush 69\ninvokestatic #7\nreturn\n")
}

@(test)
test_switches_all_alignments :: proc(t: ^testing.T) {
	for align in 0 ..< 4 {
		b := jvm.builder_make(context.temp_allocator)
		for _ in 0 ..< align {
			jvm.emit_none(&b, .NOP)
		}
		jvm.emit_tableswitch(&b, 32, 0, []i32{20, 24})
		jvm.emit_lookupswitch(&b, 40, []jvm.Lookup_Pair{{match = -5, offset = 28}, {match = 42, offset = 36}})
		ops := b.ops[:]

		need := jvm.encoded_ops_size(ops)
		buf := make([]u8, need, context.temp_allocator)
		relocs := make([dynamic]jvm.Relocation, context.temp_allocator)
		errors := make([dynamic]jvm.Error, context.temp_allocator)
		n, ok := jvm.encode_ops(ops, buf, &relocs, &errors)
		testing.expectf(t, ok && n == need, "align=%d encode failed (%v, %d vs %d)", align, ok, n, need)

		decoded, dn, dok := jvm.decode_ops(buf[:n], nil, &errors, context.temp_allocator)
		testing.expectf(t, dok && dn == n, "align=%d decode failed", align)

		re := make([]u8, n, context.temp_allocator)
		rn, rok := jvm.encode_ops(decoded, re, &relocs, &errors)
		testing.expectf(t, rok && rn == n && slice.equal(buf[:n], re[:rn]), "align=%d roundtrip mismatch", align)
	}
}

@(test)
test_malformed_instructions_are_rejected :: proc(t: ^testing.T) {
	cases := [?][]u8{
		{0xCB},                         // unassigned opcode
		{0xFD},                         // unassigned opcode
		{0x10},                         // truncated bipush
		{0x11, 0x01},                   // truncated sipush
		{0x12},                         // truncated ldc
		{0x13, 0x00},                   // truncated ldc_w
		{0xB8, 0x00},                   // truncated invokestatic
		{0xB9, 0x00, 0x01, 0x00, 0x00}, // invokeinterface count == 0
		{0xB9, 0x00, 0x01, 0x02, 0x01}, // invokeinterface trailing byte != 0
		{0xBA, 0x00, 0x01, 0x01, 0x00}, // invokedynamic non-zero reserved byte
		{0xBA, 0x00, 0x01, 0x00, 0x01}, // invokedynamic non-zero reserved byte
		{0xBC, 0x03},                   // newarray invalid atype (< 4)
		{0xBC, 0x0C},                   // newarray invalid atype (> 11)
		{0xC4},                         // truncated wide
		{0xC4, 0x00, 0x00, 0x01},       // wide nop (not widenable)
		{0xC4, 0xC4, 0x00, 0x01},       // wide wide
		{0xC4, 0x15, 0x00},             // truncated wide iload
		{0xC4, 0x84, 0x00, 0x01, 0x00}, // truncated wide iinc
		{0xC5, 0x00, 0x01, 0x00},       // multianewarray dimensions == 0
		// tableswitch with low (5) > high (4)
		{0xAA, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x10, 0x00, 0x00, 0x00, 0x05, 0x00, 0x00, 0x00, 0x04},
		// lookupswitch with negative npairs
		{0xAB, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x10, 0xFF, 0xFF, 0xFF, 0xFF},
		// lookupswitch with unsorted match keys (10, 5)
		{0xAB, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x10, 0x00, 0x00, 0x00, 0x02, 0x00, 0x00, 0x00, 0x0A, 0x00, 0x00, 0x00, 0x20, 0x00, 0x00, 0x00, 0x05, 0x00, 0x00, 0x00, 0x30},
	}
	for c in cases {
		_, ok := decode_one_op(c)
		testing.expectf(t, !ok, "% x unexpectedly decoded", c)
	}
}

@(test)
test_auto_widening_and_symbolic_reloc :: proc(t: ^testing.T) {
	b := jvm.builder_make(context.temp_allocator)
	jvm.emit_local(&b, .ILOAD, 300) // > 255 -> auto wide
	jvm.emit_iinc(&b, 1, 200)       // > 127 -> auto wide
	jvm.emit(&b, .INVOKESTATIC, jvm.op_cp_sym(42))

	buf := make([]u8, 64, context.temp_allocator)
	relocs := make([dynamic]jvm.Relocation, context.temp_allocator)
	errors := make([dynamic]jvm.Error, context.temp_allocator)
	n, ok := jvm.encode_ops(b.ops[:], buf, &relocs, &errors)
	testing.expect(t, ok)
	want := []u8{0xC4, 0x15, 0x01, 0x2C, 0xC4, 0x84, 0x00, 0x01, 0x00, 0xC8, 0xB8, 0x00, 0x00}
	testing.expectf(t, slice.equal(buf[:n], want), "got % x, want % x", buf[:n], want)
	testing.expect(t, len(relocs) == 1 && relocs[0].offset == 11 && relocs[0].label_id == 42 && relocs[0].type == .CP_INDEX_U16 && relocs[0].size == 2)
}

@(test)
test_format_error :: proc(t: ^testing.T) {
	b := jvm.builder_make(context.temp_allocator)
	jvm.emit(&b, .INVOKESTATIC)
	jvm.emit(&b, .BIPUSH, jvm.op_int(200))
	jvm.emit_tableswitch(&b, 16, 5, nil) // low=5, high=4
	jvm.emit_lookupswitch(&b, 16, []jvm.Lookup_Pair{{match = 10, offset = 20}, {match = 5, offset = 24}})
	jvm.emit(&b, .WIDE)

	buf := make([]u8, 64, context.temp_allocator)
	relocs := make([dynamic]jvm.Relocation, context.temp_allocator)
	errors := make([dynamic]jvm.Error, context.temp_allocator)

	_, ok := jvm.encode_ops(b.ops[:], buf, &relocs, &errors)
	testing.expect(t, !ok && len(errors) == 1)
	testing.expect_value(t, jvm.tformat_error(errors[0], b.ops[:]), "op #0 (invokestatic): expected 1 operand (u16 constant-pool index), got 0")

	testing.expect_value(t, jvm.tformat_error(jvm.Error{location = 1, code = .IMMEDIATE_OUT_OF_RANGE}, b.ops[:]), "op #1 (bipush): immediate 200 out of range [-128..=127]")
	testing.expect_value(t, jvm.tformat_error(jvm.Error{location = 2, code = .IMMEDIATE_OUT_OF_RANGE}, b.ops[:]), "op #2 (tableswitch): low (5) must be <= high (4)")
	testing.expect_value(t, jvm.tformat_error(jvm.Error{location = 3, code = .IMMEDIATE_OUT_OF_RANGE}, b.ops[:]), "op #3 (lookupswitch): match keys must be strictly increasing (5 <= 10)")
	testing.expect_value(t, jvm.tformat_error(jvm.Error{location = 4, code = .INVALID_OPCODE}, b.ops[:]), "op #4 (wide): use FLAG_WIDE or a wide index/delta on the target instruction instead of a standalone wide op")
}
