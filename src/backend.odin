package e2c

typename_to_char :: proc(name: string) -> (ret: u8) {
	switch name {
	case "int":
		ret = 'J'
	case "real":
		ret = 'D'
	case:
		panic(fmt.tprint("Unknown typename:", name))
	}
	return
}
type_to_typestring :: proc(type: ^Type, arena: ^virtual.Arena) -> string {
	str: strings.Builder
	strings.builder_init(&str, virtual.arena_allocator(arena))
	switch type.kind {
	case .Invalid:
		strings.write_string(&str, "<invalid>")
	case .Primitive:
		strings.write_byte(&str, typename_to_char(type.variant.(TypePrimitive).name))
	case .Func:
		func := type.variant.(TypeFunc)
		strings.write_byte(&str, '(')
		for param in func.params {
			strings.write_string(&str, type_to_typestring(param.type, arena))
		}
		strings.write_byte(&str, ')')
		ret, has_ret := func.ret.?
		if has_ret {
			strings.write_string(&str, type_to_typestring(ret, arena))
		} else {
			strings.write_byte(&str, 'V')

		}
	case .Array:
		arr := type.variant.(TypeArray)
		for _ in 0 ..< len(arr.lengths) {
			strings.write_byte(&str, '[')
		}
		strings.write_string(&str, type_to_typestring(arr.base, arena))
	}
	return strings.to_string(str)
}
look_for_const_stmt :: proc(p: ^UnconstPool, stmt: ^AstStmt) {
	switch s in stmt.variant {
	case ^AstIfStmt:
		panic("TODO")
	case ^AstReturnStmt:
		if expr, has_expr := s.expr.?; has_expr {
			look_for_const_expr(p, expr)
		}
	case ^AstCallStmt:
		look_for_const_expr(p, s.expr)
	case ^AstAssignStmt:
		panic("TODO")
	}

}

look_for_const_expr :: proc(p: ^UnconstPool, expr: ^AstExpr) {
	if expr.val.data != nil {
		val_int, int_ok := expr.val.data.(i64)
		val_real, real_ok := expr.val.data.(f64)
		if int_ok {
			expr.val.const_id = unconst_add(p, Unconst{UnconstLong{cast(i64be)val_int}})
		} else {
			assert(real_ok, "We have a constant, one has to be ok")
			panic("TODO")
		}
	} else {
		switch e in expr.variant {
		case ^AstIdent:
			panic("TODO")
		case ^AstBinaryExpr:
			panic("TODO")
		case ^AstLiteral:
			panic("TODO")
		case ^AstCallExpr:
			for arg in e.args {
				look_for_const_expr(p, arg)
			}
		case ^AstArrayAccess:
			panic("TODO")
		}
	}
}
gen_expr :: proc(p: ^UnconstPool, expr: ^AstExpr) {
	if expr.val.data != nil {
		val_int, int_ok := expr.val.data.(i64)
		val_real, real_ok := expr.val.data.(f64)
		if int_ok {
			const_id := p.id_le[expr.val.const_id]
			assert(const_id != 0)
			jvm.emit(p.b, .LDC2_W, jvm.op_cp(const_id))
			expr.val.const_id = unconst_add(p, Unconst{UnconstLong{cast(i64be)val_int}})
		} else {
			assert(real_ok, "We have a constant, one has to be ok")
			panic("TODO")
		}
	} else {
		switch e in expr.variant {
		case ^AstIdent:
			panic("TODO")
		case ^AstBinaryExpr:
			panic("TODO")
		case ^AstLiteral:
			panic("TODO")
		case ^AstCallExpr:
			for arg in e.args {
				gen_expr(p, arg)
			}
			const_id := p.id_le[e.name.entity.methodref_id]
			assert(const_id != 0)
			jvm.emit(p.b, .INVOKESTATIC, jvm.op_cp(const_id))
		case ^AstArrayAccess:
			panic("TODO")
		}
	}
}
gen_stmt :: proc(p: ^UnconstPool, stmt: ^AstStmt) {
	switch s in stmt.variant {
	case ^AstIfStmt:
		panic("TODO")
	case ^AstReturnStmt:
		if expr, has_expr := s.expr.?; has_expr {
			gen_expr(p, expr)
		}
		jvm.emit(p.b, .LRETURN)
	case ^AstCallStmt:
		gen_expr(p, s.expr)
	case ^AstAssignStmt:
		panic("TODO")
	}
}
builtin_name := [BuiltinId]string {
	.WriteChar = "writeChar",
	.ReadChar  = "readChar",
	.WriteInt  = "writeInt",
	.ReadInt   = "readInt",
	.WriteReal = "writeReal",
	.ReadReal  = "readReal",
	.Exit      = "exit",
}
builtin_entity := [BuiltinId]^Entity{}
builtin_generatefunc := [BuiltinId]GenerateFunc{}
generate :: proc(c: ^Checker, class_name: string, out_path: string) -> (ok: bool) {
	out_decl: bytes.Buffer
	out := &out_decl
	pool := UnconstPool{}
	pool.c = c
	unconst_add(&pool, Unconst{}) // nil
	object_class := unconst_add(&pool, Unconst{UnconstClass{name = "java/lang/Object"}})
	pool.this_class = unconst_add(&pool, Unconst{UnconstClass{name = class_name}})
	pool.code_attr_name = unconst_add(&pool, Unconst{UnconstUtf8{"Code"}})
	source_file_attr_name := unconst_add(&pool, Unconst{UnconstUtf8{"SourceFile"}})
	main_method_name := unconst_add(&pool, Unconst{UnconstUtf8{"main"}})
	source_file_name := unconst_add(&pool, Unconst{UnconstUtf8{c.m.filename}})
	main_method_descriptor := unconst_add(&pool, Unconst{UnconstUtf8{"([Ljava/lang/String;)V"}})
	e2main_descriptor := unconst_add(&pool, Unconst{UnconstUtf8{"()J"}})
	system_class := unconst_add(&pool, Unconst{UnconstClass{name = "java/lang/System"}})
	printstream_class := unconst_add(&pool, Unconst{UnconstClass{name = "java/io/PrintStream"}})
	printstream_println := unconst_add(
		&pool,
		Unconst {
			UnconstMethodref {
				class = printstream_class,
				name_and_type = {name = "println", type = "(Ljava/lang/String;)V"},
			},
		},
	)
	printstream_print_char := unconst_add(
		&pool,
		Unconst {
			UnconstMethodref {
				class = printstream_class,
				name_and_type = {name = "print", type = "(C)V"},
			},
		},
	)
	printstream_print_long := unconst_add(
		&pool,
		Unconst {
			UnconstMethodref {
				class = printstream_class,
				name_and_type = {name = "print", type = "(J)V"},
			},
		},
	)
	sys_out := unconst_add(
		&pool,
		Unconst {
			UnconstFieldref {
				class = system_class,
				name_and_type = {name = "out", type = "Ljava/io/PrintStream;"},
			},
		},
	)
	e2main_methodref := unconst_add(
		&pool,
		Unconst {
			UnconstMethodref {
				class = pool.this_class,
				name_and_type = {name = "main", type = "()J"},
			},
		},
	)
	sys_exit := unconst_add(
		&pool,
		Unconst {
			UnconstMethodref{class = system_class, name_and_type = {name = "exit", type = "(I)V"}},
		},
	)
	pool.method_count = 1 // entry
	main_found := false
	for decl in c.m.decls {
		switch d in decl.variant {
		case ^AstVarDecl:
			panic("TODO")
		case ^AstFuncDecl:
			pool.method_count += 1
			if d.name.tok.text == "main" {
				main_found = true
				if !types_equal(d.name.entity.type, t_main) {
					error(c.m, d.pos, "has to be func main(): int")
					return
				}
			}
			for d in d.body.decls {
				// TODO:
			}
			gen := GenerateFunc{}
			gen.func = d
			gen.name = unconst_add(&pool, Unconst{UnconstUtf8{d.name.tok.text}})
			gen.type = unconst_add(
				&pool,
				Unconst{UnconstUtf8{type_to_typestring(d.name.entity.type, &c.arena)}},
			)
			d.name.entity.unconst_id = unconst_add(
				&pool,
				Unconst{UnconstNameAndTypeManual{gen.name, gen.type}},
			)
			d.name.entity.methodref_id = unconst_add(
				&pool,
				Unconst{UnconstMethodrefManual{pool.this_class, d.name.entity.unconst_id}},
			)
			for s in d.body.stmts {
				look_for_const_stmt(&pool, s)
			}
			append(&pool.funcs, gen)
		}
	}
	for builtin, i in builtin_entity {
		if builtin != nil { 	// TODO: add all builtins to remove this check
			pool.method_count += 1
			gen := &builtin_generatefunc[i]
			gen.name = unconst_add(&pool, Unconst{UnconstUtf8{builtin.name}})
			gen.type = unconst_add(
				&pool,
				Unconst{UnconstUtf8{type_to_typestring(builtin.type, &c.arena)}},
			)
			builtin.unconst_id = unconst_add(
				&pool,
				Unconst{UnconstNameAndTypeManual{gen.name, gen.type}},
			)
			builtin.methodref_id = unconst_add(
				&pool,
				Unconst{UnconstMethodrefManual{pool.this_class, builtin.unconst_id}},
			)
		}
	}
	unconst_write(&pool)
	header := ClassHeader {
		magic               = 0xCAFEBABE,
		minor_version       = 0,
		major_version       = 61,
		constant_pool_count = u16be(pool.count),
	}
	bytes.buffer_write(out, bytes_from_type(&header))
	bytes.buffer_write(out, bytes.buffer_to_bytes(&pool.buf))
	header2 := ClassHeader2 {
		access_flags     = transmute(u16be)AccessFlags{.Public}, // TODO: add .Super
		this_class       = pool.id_to_const_id[pool.this_class],
		super_class      = pool.id_to_const_id[object_class],
		interfaces_count = 0,
	}
	bytes.buffer_write(out, bytes_from_type(&header2))
	// TODO: write interfaces
	fields_count: u16be = 0
	bytes.buffer_write(out, bytes_from_type(&fields_count))
	// TODO: write fields


	if !main_found {
		error(c.m, Pos{}, "No main function in program")
		return
	}
	methods_count := u16be(pool.method_count)
	bytes.buffer_write(out, bytes_from_type(&methods_count))
	for func in pool.funcs {
		func_header := MethodInfo {
			access_flags     = transmute(u16be)AccessFlags{.Public, .Static},
			name_index       = pool.id_to_const_id[func.name],
			descriptor_index = pool.id_to_const_id[func.type],
			attributes_count = 1,
		}
		bytes.buffer_write(out, bytes_from_type(&func_header.header))
		b := jvm.builder_make()
		pool.b = &b
		defer pool.b = nil
		for stmt in func.func.body.stmts {
			gen_stmt(&pool, stmt)
		}
		ret, has_ret := func.func.ret_type.?
		if has_ret {
			switch ret.name.text {
			case "int":
				jvm.emit(&b, .BIPUSH, jvm.op_byte(0))
				jvm.emit(&b, .I2L)
				jvm.emit(&b, .LRETURN)
			case "real":
				jvm.emit(&b, .BIPUSH, jvm.op_byte(0))
				jvm.emit(&b, .I2D)
				jvm.emit(&b, .DRETURN)
			case:
				panic(fmt.tprint("TODO:", ret))
			}
		}
		code_max_len := jvm.encoded_ops_size(b.ops[:])
		code_buf := make([]u8, code_max_len, context.temp_allocator)
		relocs := make([dynamic]jvm.Relocation, context.temp_allocator)
		errors := make([dynamic]jvm.Error, context.temp_allocator)
		code_len, ok_code := jvm.encode_ops(b.ops[:], code_buf, &relocs, &errors)
		code := code_buf[:code_len]
		assert(len(relocs) == 0) // we aren't using any for now
		if !ok_code {
			for e in errors {
				fmt.eprintln(jvm.tformat_error(e, b.ops[:]))
			}
			return
		}
		gen_func_tail(out, code, &pool)
	}
	// public static void main(String[] args)
	{
		main_method := MethodInfo {
			access_flags     = transmute(u16be)AccessFlags{.Public, .Static},
			name_index       = pool.id_to_const_id[main_method_name],
			descriptor_index = pool.id_to_const_id[main_method_descriptor],
			attributes_count = 1,
		}
		bytes.buffer_write(out, bytes_from_type(&main_method.header))

		b := jvm.builder_make()
		jvm.emit(&b, .INVOKESTATIC, jvm.op_cp(pool.id_le[e2main_methodref]))
		jvm.emit(&b, .L2I)
		jvm.emit(&b, .INVOKESTATIC, jvm.op_cp(pool.id_le[sys_exit]))
		jvm.emit(&b, .RETURN)
		code_max_len := jvm.encoded_ops_size(b.ops[:])
		code_buf := make([]u8, code_max_len, context.temp_allocator)
		relocs := make([dynamic]jvm.Relocation, context.temp_allocator)
		errors := make([dynamic]jvm.Error, context.temp_allocator)
		code_len, ok_code := jvm.encode_ops(b.ops[:], code_buf, &relocs, &errors)
		assert(len(relocs) == 0) // we aren't using any for now
		if !ok_code {
			for e in errors {
				fmt.eprintln(jvm.tformat_error(e, b.ops[:]))
			}
			return
		}
		code := code_buf[:code_len]
		gen_func_tail(out, code, &pool)
	}
	{
		func := builtin_generatefunc[.WriteChar]
		func_header := MethodInfo {
			access_flags     = transmute(u16be)AccessFlags{.Public, .Static},
			name_index       = pool.id_to_const_id[func.name],
			descriptor_index = pool.id_to_const_id[func.type],
			attributes_count = 1,
		}
		bytes.buffer_write(out, bytes_from_type(&func_header.header))
		b := jvm.builder_make()
		pool.b = &b
		defer pool.b = nil
		jvm.emit(&b, .GETSTATIC, jvm.op_cp(pool.id_le[sys_out]))
		jvm.emit(&b, .LLOAD_0)
		jvm.emit(&b, .L2I)
		jvm.emit(&b, .I2C)
		jvm.emit(&b, .INVOKEVIRTUAL, jvm.op_cp(pool.id_le[printstream_print_char]))
		jvm.emit(&b, .BIPUSH, jvm.op_byte(1))
		jvm.emit(&b, .I2L)
		jvm.emit(&b, .LRETURN)
		code_max_len := jvm.encoded_ops_size(b.ops[:])
		code_buf := make([]u8, code_max_len, context.temp_allocator)
		relocs := make([dynamic]jvm.Relocation, context.temp_allocator)
		errors := make([dynamic]jvm.Error, context.temp_allocator)
		code_len, ok_code := jvm.encode_ops(b.ops[:], code_buf, &relocs, &errors)
		code := code_buf[:code_len]
		assert(len(relocs) == 0) // we aren't using any for now
		if !ok_code {
			for e in errors {
				fmt.eprintln(jvm.tformat_error(e, b.ops[:]))
			}
			return
		}
		gen_func_tail(out, code, &pool)
	}
	{
		func := builtin_generatefunc[.WriteInt]
		func_header := MethodInfo {
			access_flags     = transmute(u16be)AccessFlags{.Public, .Static},
			name_index       = pool.id_to_const_id[func.name],
			descriptor_index = pool.id_to_const_id[func.type],
			attributes_count = 1,
		}
		bytes.buffer_write(out, bytes_from_type(&func_header.header))
		b := jvm.builder_make()
		pool.b = &b
		defer pool.b = nil
		jvm.emit(&b, .GETSTATIC, jvm.op_cp(pool.id_le[sys_out]))
		jvm.emit(&b, .LLOAD_0)
		jvm.emit(&b, .INVOKEVIRTUAL, jvm.op_cp(pool.id_le[printstream_print_long]))
		jvm.emit(&b, .BIPUSH, jvm.op_byte(1))
		jvm.emit(&b, .I2L)
		jvm.emit(&b, .LRETURN)
		code_max_len := jvm.encoded_ops_size(b.ops[:])
		code_buf := make([]u8, code_max_len, context.temp_allocator)
		relocs := make([dynamic]jvm.Relocation, context.temp_allocator)
		errors := make([dynamic]jvm.Error, context.temp_allocator)
		code_len, ok_code := jvm.encode_ops(b.ops[:], code_buf, &relocs, &errors)
		code := code_buf[:code_len]
		assert(len(relocs) == 0) // we aren't using any for now
		if !ok_code {
			for e in errors {
				fmt.eprintln(jvm.tformat_error(e, b.ops[:]))
			}
			return
		}
		gen_func_tail(out, code, &pool)
	}

	attributes_count: u16be = 1
	bytes.buffer_write(out, bytes_from_type(&attributes_count))
	source_file_name_id := pool.id_to_const_id[source_file_name]
	source_info := AttributeInfo {
		attribute_name_index = pool.id_to_const_id[source_file_attr_name],
		attribute_length     = size_of(source_file_name_id),
	}
	bytes.buffer_write(out, bytes_from_type(&source_info.header))
	bytes.buffer_write(out, bytes_from_type(&source_file_name_id))

	erros := os.write_entire_file(out_path, bytes.buffer_to_bytes(out))
	error_crash(erros)

	ok = true
	return
}
gen_func_tail :: proc(out: ^bytes.Buffer, code: []u8, pool: ^UnconstPool) {
	exception_table_length: u16be = 0
	code_attributes_count: u16be = 0
	code_attr_len :=
		size_of(CodeAttributeHeader) +
		len(code) +
		size_of(exception_table_length) +
		size_of(code_attributes_count)
	code_info := AttributeInfo {
		attribute_name_index = pool.id_to_const_id[pool.code_attr_name],
		attribute_length     = u32be(code_attr_len),
	}
	bytes.buffer_write(out, bytes_from_type(&code_info.header))
	code_header := CodeAttributeHeader {
		max_stack   = 256, // TODO: actually calculate these
		max_locals  = 32, // TODO: actually calculate these
		code_length = u32be(len(code)),
	}
	bytes.buffer_write(out, bytes_from_type(&code_header))
	bytes.buffer_write(out, code)
	bytes.buffer_write(out, bytes_from_type(&exception_table_length))
	bytes.buffer_write(out, bytes_from_type(&code_attributes_count))
}


/*
   ClassFile {
    u4             magic;
    u2             minor_version;
    u2             major_version;
    u2             constant_pool_count;
    cp_info        constant_pool[constant_pool_count-1];
    u2             access_flags;
    u2             this_class;
    u2             super_class;
    u2             interfaces_count;
    u2             interfaces[interfaces_count];
    u2             fields_count;
    field_info     fields[fields_count];
    u2             methods_count;
    method_info    methods[methods_count];
    u2             attributes_count;
    attribute_info attributes[attributes_count];
}
*/
ClassHeader :: bit_field [10]u8 {
	magic:               u32be | 32 `fmt:"x"`,
	minor_version:       u16be | 16,
	major_version:       u16be | 16,
	constant_pool_count: u16be | 16,
}
ClassHeader2 :: bit_field [8]u8 {
	access_flags:     u16be | 16 `fmt:"x"`,
	this_class:       u16be | 16,
	super_class:      u16be | 16,
	interfaces_count: u16be | 16,
}

ConstantTag :: enum u8 {
	Utf8               = 1,
	Integer            = 3,
	Float              = 4,
	Long               = 5,
	Double             = 6,
	Class              = 7,
	String             = 8,
	Fieldref           = 9,
	Methodref          = 10,
	InterfaceMethodref = 11,
	NameAndType        = 12,
	MethodHandle       = 15,
	MethodType         = 16,
	Dynamic            = 17,
	InvokeDynamic      = 18,
	Module             = 19,
	Package            = 20,
}
ConstMethodrefInfo :: bit_field [5]u8 {
	tag:                 ConstantTag | 8,
	class_index:         u16be       | 16,
	name_and_type_index: u16be       | 16,
}
ConstNameAndTypeInfo :: bit_field [5]u8 {
	tag:              ConstantTag | 8,
	name_index:       u16be       | 16,
	descriptor_index: u16be       | 16,
}
ConstClassInfo :: bit_field [3]u8 {
	tag:        ConstantTag | 8,
	name_index: u16be       | 16,
}
ConstStringInfo :: bit_field [3]u8 {
	tag:          ConstantTag | 8,
	string_index: u16be       | 16,
}
ConstLongInfo :: bit_field [9]u8 {
	tag:        ConstantTag | 8,
	high_bytes: u32be       | 32,
	low_bytes:  u32be       | 32,
}
from_slice :: proc "contextless" (buf: []u8, $T: typeid) -> (T, bool) #optional_ok {
	return slice.to_type(buf[:size_of(T)], T)
}

ConstFieldrefInfo :: distinct ConstMethodrefInfo
ConstInterfaceMethodrefInfo :: distinct ConstMethodrefInfo
ConstUtf8Info :: struct {
	using header: bit_field [3]u8 {
		tag:    ConstantTag | 8,
		length: u16be       | 16,
	},
	bytes:        [0]u8,
}
AccessFlag :: enum {
	Public     = 0,
	Private    = 1,
	Protected  = 2,
	Static     = 3,
	Final      = 4,
	Super      = 5,
	Interface  = 9,
	Abstract   = 10,
	Synthetic  = 12,
	Annotation = 13,
	Enum       = 14,
}
AccessFlags :: distinct bit_set[AccessFlag;u16be]

@(test)
access_flags_test :: proc(t: ^testing.T) {
	access_public: u16be = 0x0001
	access_private: u16be = 0x0002
	access_protected: u16be = 0x0004
	access_static: u16be = 0x0008
	access_final: u16be = 0x0010
	access_super: u16be = 0x0020
	access_interface: u16be = 0x0200
	access_abstract: u16be = 0x0400
	access_synthetic: u16be = 0x1000
	access_annotation: u16be = 0x2000
	access_enum: u16be = 0x4000
	testing.expect(
		t,
		AccessFlags{.Private} == transmute(AccessFlags)access_private,
		fmt.tprint("expected", transmute(AccessFlags)access_private, "got", AccessFlags{.Private}),
	)
	testing.expect(
		t,
		AccessFlags{.Public} == transmute(AccessFlags)access_public,
		fmt.tprint("expected", transmute(AccessFlags)access_public, "got", AccessFlags{.Public}),
	)
	testing.expect(
		t,
		AccessFlags{.Protected} == transmute(AccessFlags)access_protected,
		fmt.tprint(
			"expected",
			transmute(AccessFlags)access_protected,
			"got",
			AccessFlags{.Protected},
		),
	)
	testing.expect(
		t,
		AccessFlags{.Static} == transmute(AccessFlags)access_static,
		fmt.tprint("expected", transmute(AccessFlags)access_static, "got", AccessFlags{.Static}),
	)
	testing.expect(
		t,
		AccessFlags{.Final} == transmute(AccessFlags)access_final,
		fmt.tprint("expected", transmute(AccessFlags)access_final, "got", AccessFlags{.Final}),
	)
	testing.expect(
		t,
		AccessFlags{.Super} == transmute(AccessFlags)access_super,
		fmt.tprint("expected", transmute(AccessFlags)access_super, "got", AccessFlags{.Super}),
	)
	testing.expect(
		t,
		AccessFlags{.Interface} == transmute(AccessFlags)access_interface,
		fmt.tprint(
			"expected",
			transmute(AccessFlags)access_interface,
			"got",
			AccessFlags{.Interface},
		),
	)
	testing.expect(
		t,
		AccessFlags{.Abstract} == transmute(AccessFlags)access_abstract,
		fmt.tprint(
			"expected",
			transmute(AccessFlags)access_abstract,
			"got",
			AccessFlags{.Abstract},
		),
	)
	testing.expect(
		t,
		AccessFlags{.Synthetic} == transmute(AccessFlags)access_synthetic,
		fmt.tprint(
			"expected",
			transmute(AccessFlags)access_synthetic,
			"got",
			AccessFlags{.Synthetic},
		),
	)
	testing.expect(
		t,
		AccessFlags{.Annotation} == transmute(AccessFlags)access_annotation,
		fmt.tprint(
			"expected",
			transmute(AccessFlags)access_annotation,
			"got",
			AccessFlags{.Annotation},
		),
	)
	testing.expect(
		t,
		AccessFlags{.Enum} == transmute(AccessFlags)access_enum,
		fmt.tprint("expected", transmute(AccessFlags)access_enum, "got", AccessFlags{.Enum}),
	)
}

/*
   method_info {
    u2             access_flags;
    u2             name_index;
    u2             descriptor_index;
    u2             attributes_count;
    attribute_info attributes[attributes_count];
}
*/
AttributeInfo :: struct {
	using header: bit_field [6]u8 {
		attribute_name_index: u16be | 16,
		attribute_length:     u32be | 32,
	},
	info:         [0]u8,
}
MethodInfo :: struct {
	using header: bit_field [8]u8 {
		access_flags:     u16be | 16,
		name_index:       u16be | 16,
		descriptor_index: u16be | 16,
		attributes_count: u16be | 16,
	},
	attributes:   [0]AttributeInfo,
}
ClassLocations :: struct {
	constant_pool: [dynamic]^ConstantTag,
	methods:       [dynamic]^MethodInfo,
}
error_crash :: proc(
	err: $T,
	message: string = "",
	loc := #caller_location,
) where intrinsics.type_has_nil(T) {
	if err != nil {
		@(cold)
		internal :: proc(err: $T, message: string, loc: runtime.Source_Code_Location) {
			fmt.eprint(loc, " Error: ", err, sep = "")
			if message != "" {
				fmt.eprintln(":", message)
			} else {
				fmt.eprintln()
			}
			intrinsics.trap()
		}
		internal(err, message, loc)
	}

}
UnconstPool :: struct {
	elems:          [dynamic]Unconst,
	id_to_const_id: [dynamic]u16be,
	id_le:          [dynamic]u16,
	buf:            bytes.Buffer,
	count:          int,
	code_attr_name: int,
	method_count:   int,
	funcs:          [dynamic]GenerateFunc,
	global_lookup:  map[string]u16be, // write 0 to request
	c:              ^Checker,
	b:              ^jvm.Builder,
	this_class:     int,
}
GenerateFunc :: struct {
	name: int,
	type: int,
	func: ^AstFuncDecl,
}
Unconst :: struct {
	v: union {
		string,
		UnconstUtf8,
		UnconstClass,
		UnconstLong,
		UnconstMethodref,
		UnconstFieldref,
		UnconstNameAndTypeManual,
		UnconstMethodrefManual,
	},
}
UnconstLong :: struct {
	int: i64be,
}
UnconstClass :: struct {
	name: string,
}
UnconstUtf8 :: struct {
	str: string,
}
UnconstNameAndTypeManual :: struct {
	name: int,
	type: int,
}
UnconstNameAndType :: struct {
	name: string,
	type: string,
}
UnconstFieldref :: distinct UnconstMethodref
UnconstMethodrefManual :: struct {
	class:         int, //preexisting id
	name_and_type: int,
}
UnconstMethodref :: struct {
	class:         int, //preexisting id
	name_and_type: UnconstNameAndType,
}
bytes_from_type :: proc(type: ^$T) -> []u8 {
	return transmute([]u8)runtime.Raw_Slice{rawptr(type), size_of(type^)}
}
unconst_write :: proc(pool: ^UnconstPool) {
	assert(pool.elems[0] == {})
	append(&pool.id_to_const_id, {})
	append(&pool.id_le, {})
	pool.count += 1 // fake null element
	for element in pool.elems[1:] {
		id_start := pool.count
		own_id := u16be(pool.count)
		append(&pool.id_to_const_id, own_id)
		append(&pool.id_le, u16(pool.count))
		switch e in element.v {
		case UnconstClass:
			info := ConstClassInfo {
				tag        = .Class,
				name_index = own_id + 1,
			}
			info_slice := bytes_from_type(&info)
			bytes.buffer_write(&pool.buf, info_slice[:])
			pool.count += 1
			name_bytes := transmute([]u8)e.name
			name := ConstUtf8Info {
				tag    = .Utf8,
				length = u16be(len(name_bytes)),
			}
			bytes.buffer_write(&pool.buf, bytes_from_type(&name.header))
			bytes.buffer_write(&pool.buf, name_bytes)
			pool.count += 1
		case UnconstLong:
			data := transmute([8]u8)e.int
			info := ConstLongInfo {
				tag        = .Long,
				high_bytes = from_slice(data[:4], u32be),
				low_bytes  = from_slice(data[4:], u32be),
			}
			bytes.buffer_write(&pool.buf, bytes_from_type(&info))
			pool.count += 2 // because jvm is weird: `In retrospect, making 8-byte constants take two constant pool entries was a poor choice.`
		case string:
			info := ConstStringInfo {
				tag          = .String,
				string_index = own_id + 1,
			}
			bytes.buffer_write(&pool.buf, bytes_from_type(&info))
			pool.count += 1
			{
				str_bytes := transmute([]u8)e
				str := ConstUtf8Info {
					tag    = .Utf8,
					length = u16be(len(str_bytes)),
				}
				bytes.buffer_write(&pool.buf, bytes_from_type(&str.header))
				bytes.buffer_write(&pool.buf, str_bytes)
				pool.count += 1
			}
		case UnconstNameAndTypeManual:
			assert(e.name < pool.count, "Must be forward-declared")
			assert(e.type < pool.count, "Must be forward-declared")
			name := pool.id_to_const_id[e.name]
			type := pool.id_to_const_id[e.type]
			nat := ConstNameAndTypeInfo {
				tag              = .NameAndType,
				name_index       = name,
				descriptor_index = type,
			}
			bytes.buffer_write(&pool.buf, bytes_from_type(&nat))
			pool.count += 1
		case UnconstUtf8:
			str_bytes := transmute([]u8)e.str
			str := ConstUtf8Info {
				tag    = .Utf8,
				length = u16be(len(str_bytes)),
			}
			bytes.buffer_write(&pool.buf, bytes_from_type(&str.header))
			bytes.buffer_write(&pool.buf, str_bytes)
			pool.count += 1
		case UnconstMethodrefManual:
			assert(e.class < pool.count, "Classes must be forward-declared here")
			class := pool.id_to_const_id[e.class]
			nat := pool.id_to_const_id[e.name_and_type]
			info := ConstMethodrefInfo {
				tag                 = .Methodref,
				class_index         = class,
				name_and_type_index = nat,
			}
			bytes.buffer_write(&pool.buf, bytes_from_type(&info))
			pool.count += 1
		case UnconstFieldref:
			assert(e.class < pool.count, "Classes must be forward-declared here")
			class := pool.id_to_const_id[e.class]
			info := ConstFieldrefInfo {
				tag                 = .Fieldref,
				class_index         = class,
				name_and_type_index = own_id + 1,
			}
			bytes.buffer_write(&pool.buf, bytes_from_type(&info))
			pool.count += 1
			own_id += 1
			nat := ConstNameAndTypeInfo {
				tag              = .NameAndType,
				name_index       = own_id + 1,
				descriptor_index = own_id + 2,
			}
			bytes.buffer_write(&pool.buf, bytes_from_type(&nat))
			pool.count += 1
			{
				str_bytes := transmute([]u8)e.name_and_type.name
				str := ConstUtf8Info {
					tag    = .Utf8,
					length = u16be(len(str_bytes)),
				}
				bytes.buffer_write(&pool.buf, bytes_from_type(&str.header))
				bytes.buffer_write(&pool.buf, str_bytes)
				pool.count += 1

			}
			{
				str_bytes := transmute([]u8)e.name_and_type.type
				str := ConstUtf8Info {
					tag    = .Utf8,
					length = u16be(len(str_bytes)),
				}
				bytes.buffer_write(&pool.buf, bytes_from_type(&str.header))
				bytes.buffer_write(&pool.buf, str_bytes)
				pool.count += 1

			}
		case UnconstMethodref:
			assert(e.class < pool.count, "Classes must be forward-declared here")
			class := pool.id_to_const_id[e.class]
			info := ConstMethodrefInfo {
				tag                 = .Methodref,
				class_index         = class,
				name_and_type_index = own_id + 1,
			}
			bytes.buffer_write(&pool.buf, bytes_from_type(&info))
			pool.count += 1
			own_id += 1
			nat := ConstNameAndTypeInfo {
				tag              = .NameAndType,
				name_index       = own_id + 1,
				descriptor_index = own_id + 2,
			}
			bytes.buffer_write(&pool.buf, bytes_from_type(&nat))
			pool.count += 1
			{
				str_bytes := transmute([]u8)e.name_and_type.name
				str := ConstUtf8Info {
					tag    = .Utf8,
					length = u16be(len(str_bytes)),
				}
				bytes.buffer_write(&pool.buf, bytes_from_type(&str.header))
				bytes.buffer_write(&pool.buf, str_bytes)
				pool.count += 1

			}
			{
				str_bytes := transmute([]u8)e.name_and_type.type
				str := ConstUtf8Info {
					tag    = .Utf8,
					length = u16be(len(str_bytes)),
				}
				bytes.buffer_write(&pool.buf, bytes_from_type(&str.header))
				bytes.buffer_write(&pool.buf, str_bytes)
				pool.count += 1

			}
		case:
			ensure(false, fmt.tprint("TODO:", e))
		}
		id_end := pool.count
		assert(id_start < id_end, "You forgot to do the +1 bro")
	}
}
unconst_add :: proc(pool: ^UnconstPool, elem: Unconst) -> (id: int) {
	id = len(pool.elems)
	append(&pool.elems, elem)
	return
}
constant_string :: proc(tag: ^ConstantTag) -> string {
	assert(tag^ == .Utf8)
	info := cast(^ConstUtf8Info)tag
	return string((cast([^]u8)(&info.bytes))[:info.length])
}

CodeAttributeHeader :: bit_field [8]u8 {
	max_stack:   u16be | 16,
	max_locals:  u16be | 16, // parameters also count btw
	code_length: u32be | 32,
}


import "../rexcode/ir/jvm"
import "base:intrinsics"
import "base:runtime"
import "core:bytes"
import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
