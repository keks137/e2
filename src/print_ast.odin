package e2c
print_expr :: proc(expr: ^AstExpr) {
	switch e in expr.variant {
	case ^AstIdent:
		fmt.print(e.tok.text)
	case ^AstBinaryExpr:
		print_expr(e.lhs)
		fmt.print("", e.op.text, "")
		print_expr(e.rhs)
	case ^AstLiteral:
		fmt.print(e.tok.text)
	case ^AstCallExpr:
		fmt.print(e.name.tok.text)
		fmt.print("(")
		for a, i in e.args {
			print_expr(a)
			if i != len(e.args) - 1 {
				fmt.print(", ")
			}
		}
		fmt.print(")")
	case ^AstArrayAccess:
		fmt.print(e.name.tok.text)
		for a in e.args {
			fmt.print("[")
			print_expr(a)
			fmt.print("]")
		}
	}
}
print_type :: proc(type: AstType) {
	fmt.print(type.name)
	for a in type.array_len {
		fmt.print("[")
		print_expr(a)
		fmt.print("]")
	}
}
print_body :: proc(body: AstBody) {
	for d in body.decls {
		print_var_decl(d)
	}
	for stmt in body.stmts {
		switch s in stmt.variant {
		case ^AstIfStmt:
			fmt.println("if {")
			fmt.print("cond: ")
			print_expr(s.cond)
			fmt.println()
			fmt.println("body: {")
			print_body(s.body)
			fmt.println("}")
			fmt.println("}")
		case ^AstReturnStmt:
			fmt.print("return ")
			if expr, ok := s.expr.?; ok {
				print_expr(expr)
			}
			fmt.println()
		case ^AstCallStmt:
			print_expr(s.expr)
			fmt.println()
		case ^AstAssignStmt:
			print_expr(s.lval)
			fmt.print(" := ")
			print_expr(s.rval)
			fmt.println()
		}
	}
}
print_var_decl :: proc(d: ^AstVarDecl) {
	fmt.println("var: {")
	fmt.println("name:", d.name.tok.text)
	fmt.print("type: ")
	print_type(d.type)
	fmt.println()
	fmt.println("}")
}
print_module :: proc(m: ^Module) {
	for decl in m.decls {
		switch d in decl.variant {
		case ^AstVarDecl:
			print_var_decl(d)
		case ^AstFuncDecl:
			fmt.println("func: {")
			fmt.println("name:", d.name.tok.text)
			if ret_type, ok := d.ret_type.?; ok {
				fmt.print("ret_type: ")
				print_type(ret_type)
			}
			fmt.println()
			fmt.println("params: {")
			for p in d.params {
				fmt.print(p.ident.tok.text)
				fmt.print(": ")
				print_type(p.type)
				fmt.println()
			}
			fmt.println("body: {")
			print_body(d.body)
			fmt.println("}")
			fmt.println("}")
		}
	}
}
import "core:fmt"
