package e2c
generate :: proc(c: ^Checker, class_name: string, out_path: string) {
	out_decl: bytes.Buffer
	out := &out_decl
	unconst_pool := UnconstPool{}
	object_class := unconst_add(
		&unconst_pool,
		Unconst{tag = .Class, class = {name = "java/lang/Object"}},
	)
	this_class := unconst_add(&unconst_pool, Unconst{tag = .Class, class = {name = class_name}})
	code_attr_name := unconst_add(&unconst_pool, Unconst{tag = .Utf8, utf8 = {"Code"}})
	source_file_attr_name := unconst_add(
		&unconst_pool,
		Unconst{tag = .Utf8, utf8 = {"SourceFile"}},
	)
	main_method_name := unconst_add(&unconst_pool, Unconst{tag = .Utf8, utf8 = {"main"}})
	source_file_name := unconst_add(&unconst_pool, Unconst{tag = .Utf8, utf8 = {"hello.jappy"}})
	main_method_descriptor := unconst_add(
		&unconst_pool,
		Unconst{tag = .Utf8, utf8 = {"([Ljava/lang/String;)V"}},
	)
	system_class := unconst_add(
		&unconst_pool,
		Unconst{tag = .Class, class = {name = "java/lang/System"}},
	)
	printstream_class := unconst_add(
		&unconst_pool,
		Unconst{tag = .Class, class = {name = "java/io/PrintStream"}},
	)
	sys_exit := unconst_add(
		&unconst_pool,
		Unconst {
			tag = .Methodref,
			methodref = {class = system_class, name_and_type = {name = "exit", type = "(I)V"}},
		},
	)
	sys_out := unconst_add(
		&unconst_pool,
		Unconst {
			tag = .Fieldref,
			fieldref = {
				class = system_class,
				name_and_type = {name = "out", type = "Ljava/io/PrintStream;"},
			},
		},
	)
	hello_str := unconst_add(&unconst_pool, Unconst{tag = .String, str = "Hellope, World!"})
	printstream_println := unconst_add(
		&unconst_pool,
		Unconst {
			tag = .Methodref,
			methodref = {
				class = printstream_class,
				name_and_type = {name = "println", type = "(Ljava/lang/String;)V"},
			},
		},
	)

	unconst_write(&unconst_pool)
	header := ClassHeader {
		magic               = 0xCAFEBABE,
		minor_version       = 0,
		major_version       = 61,
		constant_pool_count = u16be(unconst_pool.count),
	}
	bytes.buffer_write(out, bytes_from_type(&header))
	bytes.buffer_write(out, bytes.buffer_to_bytes(&unconst_pool.buf))
	header2 := ClassHeader2 {
		access_flags     = transmute(u16be)AccessFlags{.Public}, // TODO: add .Super
		this_class       = unconst_pool.id_to_const_id[this_class],
		super_class      = unconst_pool.id_to_const_id[object_class],
		interfaces_count = 0,
	}
	bytes.buffer_write(out, bytes_from_type(&header2))
	// TODO: write interfaces
	fields_count: u16be = 0
	bytes.buffer_write(out, bytes_from_type(&fields_count))
	// TODO: write fields

	methods_count: u16be = 1
	bytes.buffer_write(out, bytes_from_type(&methods_count))
	main_method := MethodInfo {
		access_flags     = transmute(u16be)AccessFlags{.Public, .Static},
		name_index       = unconst_pool.id_to_const_id[main_method_name],
		descriptor_index = unconst_pool.id_to_const_id[main_method_descriptor],
		attributes_count = 1,
	}
	bytes.buffer_write(out, bytes_from_type(&main_method.header))


	b := jvm.builder_make()
	jvm.emit(&b, .GETSTATIC, jvm.op_cp(unconst_pool.id_le[sys_out]))
	jvm.emit(&b, .LDC, jvm.op_cp(unconst_pool.id_le[hello_str]))
	jvm.emit(&b, .INVOKEVIRTUAL, jvm.op_cp(unconst_pool.id_le[printstream_println]))
	jvm.emit_bipush(&b, 69)
	jvm.emit(&b, .INVOKESTATIC, jvm.op_cp(unconst_pool.id_le[sys_exit]))
	jvm.emit(&b, .RETURN)
	code_max_len := jvm.encoded_ops_size(b.ops[:])
	code_buf := make([]u8, code_max_len, context.temp_allocator)
	relocs := make([dynamic]jvm.Relocation, context.temp_allocator)
	errors := make([dynamic]jvm.Error, context.temp_allocator)
	code_len, ok := jvm.encode_ops(b.ops[:], code_buf, &relocs, &errors)
	assert(len(relocs) == 0) // we aren't using any for now
	if !ok {
		for e in errors {
			fmt.eprintln(jvm.tformat_error(e, b.ops[:]))
		}
	}
	exception_table_length: u16be = 0
	code_attributes_count: u16be = 0
	code_attr_len :=
		size_of(CodeAttributeHeader) +
		code_len +
		size_of(exception_table_length) +
		size_of(code_attributes_count)
	code_info := AttributeInfo {
		attribute_name_index = unconst_pool.id_to_const_id[code_attr_name],
		attribute_length     = u32be(code_attr_len),
	}
	bytes.buffer_write(out, bytes_from_type(&code_info.header))
	code_header := CodeAttributeHeader {
		max_stack   = 2, // TODO: actually calculate these
		max_locals  = 1,
		code_length = u32be(code_len),
	}
	bytes.buffer_write(out, bytes_from_type(&code_header))
	bytes.buffer_write(out, code_buf)
	bytes.buffer_write(out, bytes_from_type(&exception_table_length))
	bytes.buffer_write(out, bytes_from_type(&code_attributes_count))


	attributes_count: u16be = 1
	bytes.buffer_write(out, bytes_from_type(&attributes_count))
	source_file_name_id := unconst_pool.id_to_const_id[source_file_name]
	source_info := AttributeInfo {
		attribute_name_index = unconst_pool.id_to_const_id[source_file_attr_name],
		attribute_length     = size_of(source_file_name_id),
	}
	bytes.buffer_write(out, bytes_from_type(&source_info.header))
	bytes.buffer_write(out, bytes_from_type(&source_file_name_id))

	erros := os.write_entire_file(out_path, bytes.buffer_to_bytes(out))
	error_crash(erros)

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
}
Unconst :: struct {
	tag:          ConstantTag,
	//final_id:     int,
	using fields: struct #raw_union {
		str:       string,
		utf8:      UnconstUtf8,
		class:     UnconstClass,
		methodref: UnconstMethodref,
		fieldref:  UnconstFieldref,
	},
}
UnconstClass :: struct {
	name: string,
}
UnconstUtf8 :: struct {
	str: string,
}
UnconstNameAndType :: struct {
	name: string,
	type: string,
}
UnconstFieldref :: UnconstMethodref
UnconstMethodref :: struct {
	class:         int, //preexisting id
	name_and_type: UnconstNameAndType,
}
bytes_from_type :: proc(type: ^$T) -> []u8 {
	return transmute([]u8)runtime.Raw_Slice{rawptr(type), size_of(type^)}
}
unconst_write :: proc(pool: ^UnconstPool) {
	pool.count = 1 // because class files want to have a null id
	for e, i in pool.elems {
		own_id := u16be(pool.count)
		append(&pool.id_to_const_id, own_id)
		append(&pool.id_le, u16(pool.count))
		#partial switch e.tag {
		case .Class:
			info := ConstClassInfo {
				tag        = .Class,
				name_index = own_id + 1,
			}
			info_slice := bytes_from_type(&info)
			bytes.buffer_write(&pool.buf, info_slice[:])
			pool.count += 1
			name_bytes := transmute([]u8)e.class.name
			name := ConstUtf8Info {
				tag    = .Utf8,
				length = u16be(len(name_bytes)),
			}
			bytes.buffer_write(&pool.buf, bytes_from_type(&name.header))
			bytes.buffer_write(&pool.buf, name_bytes)
			pool.count += 1
		case .String:
			info := ConstStringInfo {
				tag          = e.tag,
				string_index = own_id + 1,
			}
			bytes.buffer_write(&pool.buf, bytes_from_type(&info))
			pool.count += 1
			{
				str_bytes := transmute([]u8)e.str
				str := ConstUtf8Info {
					tag    = .Utf8,
					length = u16be(len(str_bytes)),
				}
				bytes.buffer_write(&pool.buf, bytes_from_type(&str.header))
				bytes.buffer_write(&pool.buf, str_bytes)
				pool.count += 1
			}
		case .Utf8:
			str_bytes := transmute([]u8)e.utf8.str
			str := ConstUtf8Info {
				tag    = .Utf8,
				length = u16be(len(str_bytes)),
			}
			bytes.buffer_write(&pool.buf, bytes_from_type(&str.header))
			bytes.buffer_write(&pool.buf, str_bytes)
			pool.count += 1
		case .Methodref, .Fieldref:
			assert(e.methodref.class < i, "Classes must be forward-declared here")
			class := pool.id_to_const_id[e.methodref.class]
			info := ConstMethodrefInfo {
				tag                 = e.tag,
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
				str_bytes := transmute([]u8)e.methodref.name_and_type.name
				str := ConstUtf8Info {
					tag    = .Utf8,
					length = u16be(len(str_bytes)),
				}
				bytes.buffer_write(&pool.buf, bytes_from_type(&str.header))
				bytes.buffer_write(&pool.buf, str_bytes)
				pool.count += 1

			}
			{
				str_bytes := transmute([]u8)e.methodref.name_and_type.type
				str := ConstUtf8Info {
					tag    = .Utf8,
					length = u16be(len(str_bytes)),
				}
				bytes.buffer_write(&pool.buf, bytes_from_type(&str.header))
				bytes.buffer_write(&pool.buf, str_bytes)
				pool.count += 1

			}
		case:
			ensure(false, fmt.tprint("TODO:", e.tag))
		}
	}
}
unconst_add :: proc(pool: ^UnconstPool, elem: Unconst) -> (id: int) {
	id = len(pool.elems)
	append(&pool.elems, elem)
	return
}
codegen_example :: proc() {
	b := jvm.builder_make()
	jvm.emit_bipush(&b, 69)
	jvm.emit(&b, .INVOKESTATIC, jvm.op_cp(7))
	jvm.emit(&b, .RETURN)
	sz := jvm.encoded_ops_size(b.ops[:])
	buf := make([]u8, sz, context.temp_allocator)
	relocs := make([dynamic]jvm.Relocation, context.temp_allocator)
	errors := make([dynamic]jvm.Error, context.temp_allocator)
	n, ok := jvm.encode_ops(b.ops[:], buf, &relocs, &errors)
	if !ok {
		for e in errors {
			fmt.eprintln(jvm.tformat_error(e, b.ops[:]))
		}
	}
	for byte in buf[:n] {
		fmt.printf("%02x ", byte)
	}
}
reloc_example :: proc() {
	b := jvm.builder_make()
	jvm.emit_bipush(&b, 69)
	jvm.emit(&b, .INVOKESTATIC, jvm.op_cp_sym(0))
	jvm.emit(&b, .RETURN)
	sz := jvm.encoded_ops_size(b.ops[:])
	buf := make([]u8, sz, context.temp_allocator)
	relocs := make([dynamic]jvm.Relocation, context.temp_allocator)
	errors := make([dynamic]jvm.Error, context.temp_allocator)
	n, ok := jvm.encode_ops(b.ops[:], buf, &relocs, &errors)
	if !ok {
		for e in errors {
			fmt.eprintln(jvm.tformat_error(e, b.ops[:]))
		}
	}
	for byte in buf[:n] {
		fmt.printf("%02x ", byte)
	}
	resolved_cp := []u16 {
		0 = 7, // symbol 0 -> constant pool #7
	}
	for r in relocs {
		cp_idx := resolved_cp[r.label_id]
		off := r.offset
		switch r.type {
		case .NONE:
		case .CP_INDEX_U8:
			buf[off] = u8(cp_idx)
		case .CP_INDEX_U16:
			jvm.write_u16be(buf, &off, cp_idx)
		}
	}
	for byte in buf[:n] {
		fmt.printf("%02x ", byte)
	}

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
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
