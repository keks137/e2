package e2c
EntityKind :: enum {
	Invalid,
	Func,
	Var,
	Type,
}
Entity :: struct #all_or_none {
	pos:          Pos,
	kind:         EntityKind,
	type:         ^Type,
	name:         string,
	scope:        ^Scope,
	decl:         ^AstDecl,
	mod:          ^Module,
	unconst_id:   int,
	methodref_id: int,
}
Scope :: struct {
	parent: ^Scope,
	elems:  map[string]^Entity,
}
Checker :: struct {
	arena:          virtual.Arena,
	scope:          ^Scope,
	builtin_scope:  ^Scope,
	builtin_module: ^Module,
	m:              ^Module,
	current_func:   Maybe(^Entity),
}
error :: proc(m: ^Module, pos: Pos, format: string, args: ..any) {
	fmt.eprintf("%s:", m.filename)
	fmt.eprintf("%d:%d Error: ", pos.line, pos.column)
	fmt.eprintf(format, args = args)
	source_line := m.src[pos.offset - pos.column + 1:]
	tab_bonus := 0
	for r, i in source_line {
		if r == '\n' {
			source_line = source_line[:i]
			break
		}
		if r == '\t' {
			tab_bonus += 7 // because 8 wide
		}
	}
	fmt.eprintln()
	fmt.eprintln(source_line)
	for _ in 1 ..< pos.column + tab_bonus {
		fmt.eprint(" ")
	}
	fmt.eprint("^")
	fmt.eprintln()
	m.error_count += 1
}

@(require_results)
scope_lookup :: proc(s: ^Scope, name: string) -> (e: ^Entity, ok: bool) {
	s := s
	for s != nil {
		e, ok = s.elems[name]
		if ok {
			return
		}
		s = s.parent
	}
	return
}
scope_insert :: proc(s: ^Scope, e: ^Entity) -> bool {
	if e.name in s.elems {
		error(e.mod, e.pos, "'%s' has already been defined in this scope", e.name)
	}
	s.elems[e.name] = e
	return true
}
TypeKind :: enum {
	Invalid,
	Primitive,
	Func,
	Array,
}
Type :: struct {
	kind:    TypeKind,
	variant: union {
		TypePrimitive,
		TypeFunc,
		TypeArray,
	},
}
TypePrimitive :: struct {
	name: string,
}
TypeArray :: struct {
	base:    ^Type,
	lengths: [dynamic]i64,
}

TypeFunc :: struct #all_or_none {
	params: []^Entity,
	ret:    Maybe(^Type),
	scope:  ^Scope,
}
@(require_results)
entity_new :: proc(
	m: ^Module,
	kind: EntityKind,
	pos: Pos,
	name: string,
	type: ^Type,
	scope: ^Scope,
) -> ^Entity {
	e, err := virtual.new(&m.arena, Entity)
	_ = err
	e.pos = pos
	e.kind = kind
	e.name = name
	e.type = type
	e.scope = scope
	e.mod = m
	return e
}
BuiltinId :: enum {
	WriteChar,
	ReadChar,
	WriteInt,
	ReadInt,
	WriteReal,
	ReadReal,
	Exit,
}


t_invalid := &Type{kind = .Invalid, variant = nil}
t_int := &Type{.Primitive, TypePrimitive{"int"}}
t_real := &Type{.Primitive, TypePrimitive{"real"}}
t_main := &Type{.Func, TypeFunc{params = {}, ret = t_int, scope = nil}}
checker_init :: proc(c: ^Checker) {
	c.builtin_scope, _ = virtual.new(&c.arena, Scope)
	c.builtin_module, _ = virtual.new(&c.arena, Module)
	c.builtin_module.filename = "builtin"
	s := c.builtin_scope
	e_int := entity_new(c.builtin_module, .Type, Pos{}, "int", t_int, s)
	e_real := entity_new(c.builtin_module, .Type, Pos{}, "real", t_real, s)
	scope_insert(s, e_int)
	scope_insert(s, e_real)
	c.scope = scope_new(&c.arena, c.builtin_scope)
	{
		defer scope_pop(c)
		scope_push(c)
		param := entity_new(c.builtin_module, .Var, Pos{}, "character", t_int, c.scope)
		params, _ := virtual.make(&c.arena, []^Entity, 1)
		params[0] = param
		type, _ := virtual.new(&c.arena, Type)
		type^ = Type {
			kind = .Func,
			variant = TypeFunc{params = params, ret = t_int, scope = c.scope},
		}
		func := entity_new(c.builtin_module, .Func, Pos{}, builtin_name[.WriteChar], type, s)
		scope_insert(s, func)
		builtin_entity[.WriteChar] = func
	}
	{
		defer scope_pop(c)
		scope_push(c)
		param := entity_new(c.builtin_module, .Var, Pos{}, "int", t_int, c.scope)
		params, _ := virtual.make(&c.arena, []^Entity, 1)
		params[0] = param
		type, _ := virtual.new(&c.arena, Type)
		type^ = Type {
			kind = .Func,
			variant = TypeFunc{params = params, ret = t_int, scope = c.scope},
		}
		func := entity_new(c.builtin_module, .Func, Pos{}, builtin_name[.WriteInt], type, s)
		scope_insert(s, func)
		builtin_entity[.WriteInt] = func
	}


}

find_base_type :: proc(c: ^Checker, ast_type: AstType) -> (found: ^Entity, ok: bool) {
	found, ok = scope_lookup(c.scope, ast_type.name.text)
	if !ok {
		error(c.m, ast_type.name.pos, "Undeclared type: %s", ast_type.name.text)
	} else {
		if found.kind != .Type {
			error(c.m, ast_type.name.pos, "Not a type: %s", ast_type.name.text)
			error(
				c.m,
				found.pos,
				"%s is actually a %s, declared here",
				ast_type.name.text,
				found.kind,
			)
		}
	}
	return
}
check_type :: proc(c: ^Checker, ast_type: AstType) -> (type: ^Type) {
	type = t_invalid
	found, ok := find_base_type(c, ast_type)
	if ok {
		type = found.type
		if len(ast_type.array_len) > 0 {
			base := found.type
			type, _ = virtual.new(&c.arena, Type)
			type^ = {
				kind = .Array,
				variant = TypeArray{base = base},
			}
			arr := &type.variant.(TypeArray)
			for arr_len_expr in ast_type.array_len {
				o: Operand
				check_expr(c, &o, arr_len_expr)
				if o.mode != .Const {
					error(
						c.m,
						arr_len_expr.pos,
						"Length of array must be computable at compile-time",
					)
				} else if length, ok_length := o.val.data.(i64); ok_length {
					if length >= 0 {
						append(&arr.lengths, length)
					} else {
						error(c.m, arr_len_expr.pos, "Length must be >= 0")
					}
				} else {
					error(c.m, arr_len_expr.pos, "Length of an array must be an int")
				}
			}
		}
	}
	return
}
check_decl_var :: proc(c: ^Checker, d: ^AstVarDecl) {
	type := check_type(c, d.type)
	found, ok := c.scope.elems[d.name.tok.text]
	if ok && found.kind != .Type {
		error(c.m, d.pos, "Redeclaration of %s", d.name.tok.text)
		error(c.m, found.pos, "already declared here")
	} else {
		e := entity_new(c.m, .Var, d.pos, d.name.tok.text, type, c.scope)
		e.decl = d
		d.name.entity = e
		scope_insert(c.scope, e)
	}
}
scope_push :: proc(c: ^Checker) -> ^Scope {
	c.scope = scope_new(&c.arena, c.scope)
	return c.scope
}
scope_pop :: proc(c: ^Checker) -> ^Scope {
	s := c.scope
	c.scope = s.parent
	return s
}
check_func_type :: proc(c: ^Checker, ret_type: Maybe(AstType), params: []AstParam) -> ^Type {
	t, _ := virtual.new(&c.arena, Type)
	t.kind = .Func
	t.variant = TypeFunc{}
	type := &t.variant.(TypeFunc)
	if ret, ok := ret_type.?; ok {
		type.ret = check_type(c, ret)
	}
	type.params, _ = virtual.make(&c.arena, []^Entity, len(params))
	type.scope = c.scope
	for p, i in params {
		p_type := check_type(c, p.type)
		e := entity_new(c.m, .Var, p.ident.pos, p.ident.tok.text, p_type, c.scope)
		p.ident.entity = e
		scope_insert(c.scope, e)
		type.params[i] = e
	}
	return t
}
check_decl_func :: proc(c: ^Checker, d: ^AstFuncDecl) {
	e := entity_new(c.m, .Func, d.pos, d.name.tok.text, t_invalid, c.scope)
	e.decl = d
	d.name.entity = e
	scope_insert(c.scope, e)
	scope_push(c)
	defer scope_pop(c)
	e.type = check_func_type(c, d.ret_type, d.params[:])
	assert(c.current_func == nil)
	c.current_func = e
	defer c.current_func = nil
	for decl in d.body.decls {
		check_decl_var(c, decl)
	}

}
AddressingMode :: enum {
	Invalid,
	NoVal,
	LVal,
	RVal,
	Builtin,
	Const,
	Type,
}
// intermediate value for type checks
Operand :: struct {
	expr: ^AstExpr,
	mode: AddressingMode,
	type: ^Type,
	val:  ConstVal,
}

assign_entity_to_operand :: proc(c: ^Checker, e: ^Entity, o: ^Operand, expr: ^AstExpr) {
	switch e.kind {
	case .Invalid:
		error(c.m, e.pos, "invalid entity")
		o.mode = .Invalid
		o.type = t_invalid
		o.val.data = nil
	case .Type:
		o.mode = .Type
		o.type = e.type
		o.expr = expr
		o.val.data = nil
	case .Var:
		o.mode = .LVal
		o.type = e.type
		o.expr = expr
		o.val.data = nil
	case .Func:
		o.mode = .RVal
		o.type = e.type
		o.expr = expr
		o.val.data = nil
	}

}
@(require_results)
operand_is_value :: proc(o: Operand) -> bool {
	#partial switch o.mode {
	case .RVal, .LVal, .Const:
		return true
	}
	return false
}
check_expr :: proc(c: ^Checker, o: ^Operand, expr: ^AstExpr) {
	defer {
		o.expr = expr
		expr.type = o.type
		if o.mode == .Const {
			expr.val = o.val
		}
	}
	switch e in expr.variant {
	case ^AstIdent:
		found, ok := scope_lookup(c.scope, e.tok.text)
		if !ok {
			error(c.m, e.pos, "'%s' has not been declared in scope", e.tok.text)
			o.type = t_invalid
			o.mode = .Invalid
		} else {
			assign_entity_to_operand(c, found, o, expr)
			e.entity = found
		}
	case ^AstBinaryExpr:
		lhs: Operand
		rhs: Operand
		check_expr(c, &lhs, e.lhs)
		check_expr(c, &rhs, e.rhs)
		o.val.data = nil
		o.mode = .RVal
		o.type = lhs.type
		if !types_equal(lhs.type, rhs.type) { 	// TODO: promotion
			error(c.m, e.op.pos, "mismatching types: %v vs %v", lhs.type, rhs.type)
		} else {
			if lhs.mode == .Const {
				lval_int, lint_ok := lhs.val.data.(i64)
				lval_real, lreal_ok := lhs.val.data.(f64)
				if rhs.mode == .Const {
					rval_int, rint_ok := rhs.val.data.(i64)
					rval_real, rreal_ok := rhs.val.data.(f64)
					o.mode = .Const
					#partial switch e.op.kind {
					case .Add:
						if lint_ok && rint_ok {
							o.val.data = lval_int + rval_int
						} else if lreal_ok && rreal_ok {
							o.val.data = lval_real + rval_real
						} else if lint_ok && rreal_ok {
							o.val.data = cast(f64)lval_int + rval_real
						} else if lreal_ok && rint_ok {
							o.val.data = lval_real + cast(f64)rval_int
						} else {
							panic("unreachable")
						}
					case:
						panic(fmt.tprint("unexpected operator:", e.op))
					}
				} else {
					#partial switch e.op.kind {
					}
					panic("TODO")
				}
			} else if rhs.mode == .Const {
				rval_int, rint_ok := rhs.val.data.(i64)
				rval_real, rreal_ok := rhs.val.data.(f64)
				if rint_ok {
					switch rval_int {
					case 0:
						#partial switch e.op.kind {
						case .Add, .Sub:
							o.expr = e.lhs
						case .Star:
							o.mode = .Const
						}
					case 1:
						#partial switch e.op.kind {
						case .Star, .Slash:
							o.expr = e.lhs
						}
					}
				} else {
					switch rval_real {
					case 0:
						#partial switch e.op.kind {
						case .Add, .Sub:
							o.expr = e.lhs
						case .Star:
							o.mode = .Const
						}
					case 1:
						#partial switch e.op.kind {
						case .Star, .Slash:
							o.expr = e.lhs
						}
					}
					assert(rreal_ok, "We have a constant, one has to be ok")
				}
			}
		}
	case ^AstLiteral:
		#partial switch e.tok.kind {
		case .Number:
			o.mode = .Const
			o.expr = expr
			int_val, ok_int := strconv.parse_i64(e.tok.text)
			if ok_int {
				o.type = t_int
				o.val.data = int_val
			} else if real_val, ok_real := strconv.parse_f64(e.tok.text); ok_real {
				o.type = t_real
				o.val.data = real_val
			} else {
				error(c.m, e.tok.pos, "Invalid number: %s", e.tok.text)
			}
		case:
			error(c.m, e.tok.pos, "unknown literal")
		}
	case ^AstCallExpr:
		name: Operand
		check_expr(c, &name, e.name)
		if name.type.kind != .Func {
			error(c.m, e.pos, "Not a function, can't be called")
		} else {
			func := name.type.variant.(TypeFunc)
			ret_type, has_ret := func.ret.?
			o.val.data = nil
			if has_ret {
				o.type = ret_type
				o.mode = .RVal
			} else {
				o.type = t_invalid
				o.mode = .NoVal
			}
			if len(func.params) != len(e.args) {
				error(c.m, e.pos, "Expected %i parameters, got %i", len(func.params), len(e.args))
			} else {

				for argument, i in e.args {
					arg: Operand
					check_expr(c, &arg, argument)
					if operand_is_value(arg) {
						if !types_equal(arg.type, func.params[i].type) {
							error(
								c.m,
								argument.pos,
								"Expected %v got %v",
								func.params[i].type,
								arg.type,
							)
						}
					} else {
						error(c.m, argument.pos, "Not a value")
					}
				}
			}
		}

	case ^AstArrayAccess:
		name: Operand
		check_expr(c, &name, e.name)
		if name.type.kind != .Array {
			error(c.m, e.pos, "Not an array, can't be indexed")
		} else {
			arr := name.type.variant.(TypeArray)
			o.type = arr.base
			o.val.data = nil
			o.mode = .LVal
			if len(e.args) != len(arr.lengths) {
				error(
					c.m,
					e.pos,
					"Invalid amount of indices for %i-dimensional array",
					len(arr.lengths),
				)
			}
			for arg in e.args {
				op: Operand
				check_expr(c, &op, arg)
				switch op.mode {
				case .LVal, .RVal, .Const:
				// fine
				case .NoVal, .Builtin, .Type, .Invalid:
					error(c.m, arg.pos, "Index must be value, got %v", op.mode)
				}
			}
		}
	}

}
tprint_type :: proc(t: ^Type) -> string {
	return "TODO:"
}
@(require_results)
types_equal :: proc(x: ^Type, y: ^Type) -> bool {
	if x == y {return true}
	if x == nil || y == nil {return false}
	if x.kind != y.kind {return false}
	switch x.kind {
	case .Invalid:
		return true // weird but why not
	case .Primitive:
		a := x.variant.(TypePrimitive)
		b := y.variant.(TypePrimitive)
		if a.name == b.name {return true}
	case .Func:
		a := x.variant.(TypeFunc)
		b := y.variant.(TypeFunc)
		if len(a.params) != len(b.params) {return false}
		if a.ret == nil || b.ret == nil {
			if !(a.ret == nil && b.ret == nil) {return false}
		} else {
			types_equal(a.ret.?, b.ret.?) or_return
		}
		for par, i in a.params {
			types_equal(par.type, b.params[i].type) or_return
		}
		return true
	case .Array:
		a := x.variant.(TypeArray)
		b := y.variant.(TypeArray)
		types_equal(a.base, b.base) or_return
		slice.equal(a.lengths[:], b.lengths[:]) or_return
		return true
	}
	return false
}
check_body :: proc(c: ^Checker, body: AstBody) {
	for decl in body.decls {
		check_decl_var(c, decl)
	}
	for stmt in body.stmts {
		check_stmt(c, stmt)
	}

}
check_stmt :: proc(c: ^Checker, stmt: ^AstStmt) {
	switch s in stmt.variant {
	case ^AstIfStmt:
		cond: Operand
		check_expr(c, &cond, s.cond)
		if !operand_is_value(cond) {
			error(c.m, s.cond.pos, "Condition needs to be a value")
		} else {
			check_body(c, s.body)
			else_body, has_else := s.else_body.?
			if has_else {
				check_body(c, else_body)
			}
		}
	case ^AstReturnStmt:
		rval: Operand
		rval.mode = .NoVal
		curr_func, ok_func := c.current_func.?
		if !ok_func {
			error(c.m, s.pos, "Not in a function")
		} else {
			func := curr_func.type.variant.(TypeFunc)
			ret, ok_ret := s.expr.?
			if ok_ret {
				check_expr(c, &rval, ret)

			}
			if func_ret, func_ok_ret := func.ret.?; func_ok_ret {
				// unsure how robust this pointer comparison is, but oh well
				if ok_ret && !types_equal(rval.type, func_ret) {
					error(
						c.m,
						s.expr.?.pos,
						"Function returns wrong type: expected %v, got %v",
						func_ret,
						rval.type,
					)
				}
			} else {
				if ok_ret && rval.mode != .NoVal {
					error(c.m, s.expr.?.pos, "Function doesn't return a value")
				}
			}

		}

	case ^AstCallStmt:
		o: Operand
		check_expr(c, &o, s.expr)
	case ^AstAssignStmt:
		lval: Operand
		rval: Operand
		check_expr(c, &lval, s.lval)
		if lval.mode != .LVal {
			error(c.m, s.lval.pos, "This can't be assigned to")
		}
		check_expr(c, &rval, s.rval)
		if !types_equal(lval.type, rval.type) {
			error(
				c.m,
				s.assign_symbol.pos,
				"cannot assign to left-hand-side as types do not match, %v vs %v",
				lval.type,
				rval.type,
			)
		}
	}
}
check_decl :: proc(c: ^Checker, decl: ^AstDecl) {
	switch d in decl.variant {
	case ^AstVarDecl:
		check_decl_var(c, d)
	case ^AstFuncDecl:
		check_decl_func(c, d)
	}
}
@(require_results)
scope_new :: proc(arena: ^virtual.Arena, parent: ^Scope) -> ^Scope {
	s, _ := virtual.new(arena, Scope)
	s.parent = parent
	return s
}
check :: proc(c: ^Checker, m: ^Module) {
	c.m = m
	for decl in m.decls {
		check_decl(c, decl)
	}
	for decl in m.decls {
		d, is_func := decl.variant.(^AstFuncDecl)
		if is_func {
			for stmt in d.body.stmts {
				c.current_func = d.name.entity
				defer c.current_func = nil
				check_stmt(c, stmt)
			}
		}
	}
}
import "core:fmt"
import "core:mem/virtual"
import "core:slice"
import "core:strconv"
