package e2c
TokenKind :: enum {
	Invalid,
	EOF,
	Ident,
	LBrace,
	RBrace,
	LParen,
	RParen,
	LBracket,
	RBracket,
	Star,
	Semi,
	Colon,
	Number,
	Comma,
	Add,
	Sub,
	Slash,
	Equals,
	NEquals,
	Less,
	LessEq,
	More,
	MoreEq,
	Assign,
	// Keyword
	And,
	As,
	Else,
	End,
	Func,
	If,
	Or,
	Return,
	Then,
	Var,
	While,
}

Token :: struct {
	using pos: Pos,
	kind:      TokenKind,
	text:      string,
}
Pos :: struct {
	offset: int,
	line:   int,
	column: int,
}
Tokenizer :: struct {
	using pos:        Pos,
	prev:             Token,
	current:          Token,
	curr_line_offset: int,
	ch:               rune,
	w:                int,
	data:             string,
	filename:         string,
	error_count:      int,
}
Parser :: struct {
	tok:  Tokenizer,
	prev: Token,
	curr: Token,
	m:    ^Module,
}

advance_token :: proc(p: ^Parser) -> Token {
	p.prev = p.curr
	p.curr = get_token(&p.tok)
	return p.prev
}
next_rune :: proc(tok: ^Tokenizer) -> rune {
	if tok.offset < len(tok.data) {
		tok.offset += tok.w
		tok.ch, tok.w = utf8.decode_rune_in_string(tok.data[tok.offset:])
		tok.pos.column = tok.offset - tok.curr_line_offset
	}

	if tok.offset >= len(tok.data) {
		tok.ch = utf8.RUNE_EOF
		tok.w = 1
	}
	return tok.ch
}
AnyExpr :: union #shared_nil {}
Expr :: struct {
	pos:     Pos,
	variant: AnyExpr,
}

@(require_results)
ast_new :: proc(m: ^Module, pos: Pos, $T: typeid) -> ^T {
	ptr, err := virtual.new(&m.arena, T)
	_ = err
	ptr.pos = pos
	when intrinsics.type_has_field(T, "variant") {
		ptr.variant = ptr
	}
	return ptr
}

get_token :: proc(t: ^Tokenizer) -> (tok: Token) {
	skip_whitespace :: proc(t: ^Tokenizer) -> rune {
		for t.offset < len(t.data) {
			switch t.ch {
			case ' ', '\t', '\r', '\f', '\v':
				next_rune(t)
			case '\n':
				t.line += 1
				t.curr_line_offset = t.offset
				t.pos.column = 1
				next_rune(t)
				break
			case:
				return t.ch
			}
		}
		return t.ch
	}
	skip_whitespace(t)
	tok.pos = t.pos
	ch := t.ch
	next_rune(t)
	switch ch {
	case utf8.RUNE_ERROR:
		syntax_error(t, tok.pos, "illegal character found: %c", ch)
	case utf8.RUNE_EOF, '\x00':
		tok.kind = .EOF
	case ',':
		tok.kind = .Comma
	case '{':
		tok.kind = .LBrace
	case '}':
		tok.kind = .RBrace
	case '[':
		tok.kind = .LBracket
	case ']':
		tok.kind = .RBracket
	case '(':
		tok.kind = .LParen
	case ')':
		tok.kind = .RParen
	case ';':
		tok.kind = .Semi
	case '*':
		tok.kind = .Star
	case '+':
		tok.kind = .Add
	case '-':
		tok.kind = .Sub
	case ':':
		if t.ch == '=' {
			next_rune(t)
			tok.kind = .Assign
		} else {
			tok.kind = .Colon
		}
	case '=':
		if t.ch == '=' {
			next_rune(t)
			tok.kind = .Equals
		} else {
			syntax_error(t, tok.pos, "expected `==` or `:=`, lone = is not a token")
		}
	case '!':
		if t.ch == '=' {
			next_rune(t)
			tok.kind = .NEquals
		} else {
			syntax_error(t, tok.pos, "expected `!=`, lone ! is not a token")
		}
	case '#':
		for t.offset < len(t.data) {
			if t.ch == '\n' {
				return get_token(t)
			}
			next_rune(t)
		}
	case '<':
		if t.ch == '=' {
			next_rune(t)
			tok.kind = .LessEq
		} else {
			tok.kind = .Less
		}
	case '>':
		if t.ch == '=' {
			next_rune(t)
			tok.kind = .MoreEq
		} else {
			tok.kind = .More
		}
	case '0' ..= '9':
		tok.kind = .Number
		num_loop: for t.offset < len(t.data) {
			switch t.ch {
			case '0' ..= '9':
				next_rune(t)
			case:
				break num_loop
			}
		}
		if t.ch == '.' {
			next_rune(t)
			frac_loop: for t.offset < len(t.data) {
				switch t.ch {
				case '0' ..= '9':
					next_rune(t)
				case:
					break frac_loop
				}
			}
		}
	case 'A' ..= 'Z', 'a' ..= 'z', '_':
		tok.kind = .Ident
		ident_loop: for t.offset < len(t.data) {
			switch t.ch {
			case 'A' ..= 'Z', 'a' ..= 'z', '_':
				next_rune(t)
			case '0' ..= '9':
				next_rune(t)
			case:
				break ident_loop
			}
		}

		str := t.data[tok.offset:t.offset]
		for keyword in TokenKind.And ..< TokenKind(len(TokenKind)) {
			if token_kind_string[keyword] == str {
				tok.kind = keyword
				break
			}
		}
	case:
		syntax_error(t, tok.pos, "unexpected character: %c", ch)
	}
	tok.text = t.data[tok.offset:t.offset]
	return tok
}

token_kind_string := [TokenKind]string {
	.Invalid  = "<invalid>",
	.EOF      = "<EOF>",
	.Ident    = "<identifier>",
	.Number   = "<number>",
	.LBrace   = "{",
	.RBrace   = "}",
	.LParen   = "(",
	.RParen   = ")",
	.Semi     = ";",
	.Comma    = ",",
	.LBracket = "[",
	.RBracket = "]",
	.Star     = "*",
	.Colon    = ":",
	.Add      = "+",
	.Sub      = "-",
	.Slash    = "/",
	.Equals   = "==",
	.NEquals  = "!=",
	.Less     = "<",
	.LessEq   = "<=",
	.More     = ">",
	.MoreEq   = ">=",
	.Assign   = ":=",
	// Keywords
	.And      = "and",
	.As       = "as",
	.Else     = "else",
	.End      = "end",
	.Func     = "func",
	.Then     = "then",
	.Var      = "var",
	.If       = "if",
	.Or       = "or",
	.Return   = "return",
	.While    = "while",
}

syntax_error :: proc(t: ^Tokenizer, pos: Pos, format: string, args: ..any) {
	fmt.eprintf("%s:", t.filename)
	fmt.eprintf("%d:%d Syntax Error: ", pos.line, pos.column)
	fmt.eprintf(format, args = args)
	source_line := t.data[pos.offset - pos.column + 1:]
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
	t.error_count += 1
}
@(require_results)
expect_token :: proc(p: ^Parser, kind: TokenKind) -> (Token, bool) {
	prev := p.curr
	advance_token(p)
	if prev.kind == kind {
		return prev, true
	}
	return prev, false
}
// more generic error than expect_token, but error printing built-in
expect_print :: proc(p: ^Parser, kind: TokenKind) -> (Token, bool) #optional_ok {
	prev := p.curr
	advance_token(p)
	if prev.kind == kind {
		return prev, true
	}
	syntax_error(
		&p.tok,
		prev.pos,
		"expected %s, got %s",
		token_kind_string[kind],
		token_kind_string[prev.kind],
	)
	return prev, false
}
Module :: struct {
	arena:       virtual.Arena `fmt:"-"`,
	decls:       [dynamic]^AstDecl,
	filename:    string,
	src:         string,
	error_count: int,
}
AstParam :: struct {
	ident: ^AstIdent,
	type:  AstType,
}
AstFuncDecl :: struct {
	using base: AstDecl,
	name:       ^AstIdent,
	ret_type:   Maybe(AstType),
	params:     [dynamic]AstParam,
	body:       AstBody,
}
AstVarDecl :: struct {
	using base: AstDecl,
	name:       ^AstIdent,
	type:       AstType,
}
AstType :: struct {
	pos:       Pos,
	name:      Token,
	array_len: [dynamic]^AstExpr,
}
AstBinaryExpr :: struct {
	using base: AstExpr,
	lhs:        ^AstExpr,
	rhs:        ^AstExpr,
	op:         Token,
}
ConstVal :: struct {
	data:     union {
		i64,
		f64,
	},
	const_id: int,
}
AstExpr :: struct {
	pos:     Pos,
	val:     ConstVal,
	type:    ^Type,
	variant: union #shared_nil {
		^AstIdent,
		^AstBinaryExpr,
		^AstLiteral,
		^AstCallExpr,
		^AstArrayAccess,
	},
}
AstCallExpr :: struct {
	using base: AstExpr,
	name:       ^AstIdent,
	args:       [dynamic]^AstExpr,
}
AstArrayAccess :: struct {
	using base: AstExpr,
	name:       ^AstIdent,
	args:       [dynamic]^AstExpr,
}
AstLiteral :: struct {
	using base: AstExpr,
	tok:        Token,
}
AstIdent :: struct {
	using base: AstExpr,
	tok:        Token,
	entity:     ^Entity,
}
AstDecl :: struct {
	pos:     Pos,
	variant: union #shared_nil {
		^AstVarDecl,
		^AstFuncDecl,
	},
}
parse_array_access :: proc(p: ^Parser, ident: ^AstIdent) -> (expr: ^AstExpr) {
	access := ast_new(p.m, ident.pos, AstArrayAccess)
	access.name = ident
	for p.curr.kind == .LBracket {
		expect_print(p, .LBracket)
		append(&access.args, parse_arith_expr(p))
		expect_print(p, .RBracket)
	}
	expr = access
	return
}
parse_call :: proc(p: ^Parser, ident: ^AstIdent) -> (expr: ^AstExpr) {
	expect_print(p, .LParen)
	call := ast_new(p.m, ident.pos, AstCallExpr)
	call.name = ident
	if could_be_expr(p) {
		append(&call.args, parse_arith_expr(p))
	}
	for p.curr.kind == .Comma {
		expect_print(p, .Comma)
		append(&call.args, parse_arith_expr(p))
	}
	expect_print(p, .RParen)
	expr = call
	return
}
parse_factor :: proc(p: ^Parser) -> (expr: ^AstExpr) {
	t := advance_token(p)
	#partial switch t.kind {
	case .Ident:
		ident := ast_new(p.m, t.pos, AstIdent)
		ident.tok = t
		expr = ident
		#partial switch p.curr.kind {
		case .LBracket:
			expr = parse_array_access(p, ident)
		case .LParen:
			expr = parse_call(p, ident)
		}
	case .Number:
		ident := ast_new(p.m, t.pos, AstLiteral)
		ident.tok = t
		expr = ident
	case .LParen:
		expr = parse_arith_expr(p)
		expect_print(p, .RParen)
	}
	return
}
parse_mul_expr :: proc(p: ^Parser) -> (expr: ^AstExpr) {
	lhs := parse_factor(p)
	expr = lhs
	#partial switch p.curr.kind {
	case .Star:
		op := expect_print(p, .Star)
		bin_expr := ast_new(p.m, op.pos, AstBinaryExpr)
		bin_expr.op = op
		bin_expr.lhs = lhs
		bin_expr.rhs = parse_mul_expr(p)
		expr = bin_expr
	case .Slash:
		op := expect_print(p, .Slash)
		bin_expr := ast_new(p.m, op.pos, AstBinaryExpr)
		bin_expr.op = op
		bin_expr.lhs = lhs
		bin_expr.rhs = parse_mul_expr(p)
		expr = bin_expr

	}
	return
}
parse_add_expr :: proc(p: ^Parser) -> (expr: ^AstExpr) {
	lhs := parse_mul_expr(p)
	expr = lhs
	#partial switch p.curr.kind {
	case .Add:
		op := expect_print(p, .Add)
		bin_expr := ast_new(p.m, op.pos, AstBinaryExpr)
		bin_expr.op = op
		bin_expr.lhs = lhs
		bin_expr.rhs = parse_add_expr(p)
		expr = bin_expr
	case .Sub:
		op := expect_print(p, .Sub)
		bin_expr := ast_new(p.m, op.pos, AstBinaryExpr)
		bin_expr.op = op
		bin_expr.lhs = lhs
		bin_expr.rhs = parse_add_expr(p)
		expr = bin_expr

	}
	return
}
parse_arith_expr :: parse_add_expr

parse_type :: proc(p: ^Parser) -> (type: AstType) {
	type.name = expect_print(p, .Ident)
	for p.curr.kind == .LBracket {
		expect_print(p, .LBracket)
		array_len := parse_arith_expr(p)
		append(&type.array_len, array_len)
		expect_print(p, .RBracket)
	}
	return
}
AstStmt :: struct {
	pos:     Pos,
	variant: union #shared_nil {
		^AstIfStmt,
		^AstReturnStmt,
		^AstCallStmt,
		^AstAssignStmt,
	},
}
AstReturnStmt :: struct {
	using base: AstStmt,
	expr:       Maybe(^AstExpr),
}
AstAssignStmt :: struct {
	using base:    AstStmt,
	lval:          ^AstExpr,
	rval:          ^AstExpr,
	assign_symbol: Token,
}
AstCallStmt :: struct {
	using base: AstStmt,
	expr:       ^AstExpr,
}
AstIfStmt :: struct {
	using base: AstStmt,
	cond:       ^AstExpr,
	body:       AstBody,
	else_body:  Maybe(AstBody),
}
AstBody :: struct {
	using pos: Pos,
	decls:     [dynamic]^AstVarDecl,
	stmts:     [dynamic]^AstStmt,
}
parse_compare :: proc(p: ^Parser) -> (expr: ^AstExpr) {
	lhs := parse_arith_expr(p)
	expr = lhs
	#partial switch p.curr.kind {
	case .Equals, .NEquals, .Less, .LessEq, .More, .MoreEq:
		op := advance_token(p)
		bin := ast_new(p.m, op.pos, AstBinaryExpr)
		expr = bin
		bin.lhs = lhs
		bin.op = op
		if p.curr.kind == .LParen {
			expect_print(p, .LParen)
			bin.rhs = parse_conditional(p)
			expect_print(p, .RParen)
		} else {
			bin.rhs = parse_arith_expr(p)
		}
	}
	return
}
parse_and :: proc(p: ^Parser) -> (expr: ^AstExpr) {
	lhs := parse_compare(p)
	expr = lhs
	if p.curr.kind == .And {
		op := expect_print(p, .And)
		bin := ast_new(p.m, op.pos, AstBinaryExpr)
		expr = bin
		bin.op = op
		bin.lhs = lhs
		bin.rhs = parse_and(p)
	}
	return
}
parse_or :: proc(p: ^Parser) -> (expr: ^AstExpr) {
	lhs := parse_and(p)
	expr = lhs
	if p.curr.kind == .Or {
		op := expect_print(p, .Or)
		bin := ast_new(p.m, op.pos, AstBinaryExpr)
		expr = bin
		bin.op = op
		bin.lhs = lhs
		bin.rhs = parse_or(p)
	}
	return
}
parse_conditional :: parse_or

could_be_expr :: proc(p: ^Parser) -> (ret: bool) {
	#partial switch p.curr.kind {
	case .Number, .Ident:
		ret = true
	}
	return
}

parse_stmt :: proc(p: ^Parser) -> (ret: ^AstStmt) {
	#partial switch p.curr.kind {
	case .Ident:
		ident_tok := expect_print(p, .Ident)
		ident := ast_new(p.m, ident_tok.pos, AstIdent)
		ident.tok = ident_tok
		if p.curr.kind == .LParen {
			call := ast_new(p.m, ident_tok.pos, AstCallStmt)
			ret = call
			call.expr = parse_call(p, ident)
		} else {
			assign := ast_new(p.m, ident_tok.pos, AstAssignStmt)
			ret = assign
			assign.lval = ident
			if p.curr.kind == .LBracket {
				assign.lval = parse_array_access(p, ident)
			}
			assign.assign_symbol = expect_print(p, .Assign)
			assign.rval = parse_arith_expr(p)
		}
		expect_print(p, .Semi)
	case .If:
		if_tok := expect_print(p, .If)
		if_stmt := ast_new(p.m, if_tok.pos, AstIfStmt)
		ret = if_stmt
		if_stmt.cond = parse_conditional(p)
		expect_print(p, .Then)
		if_stmt.body = parse_body(p)
		if p.curr.kind == .Else {
			expect_print(p, .Else)
			if_stmt.else_body = parse_body(p)
		}
		expect_print(p, .End)
	case .While:
		panic("todo")
	case .Return:
		return_tok := expect_print(p, .Return)
		ret_stmt := ast_new(p.m, return_tok.pos, AstReturnStmt)
		ret = ret_stmt
		if could_be_expr(p) {
			ret_stmt.expr = parse_arith_expr(p)
		}
		expect_print(p, .Semi)
	case:
		syntax_error(&p.tok, p.curr.pos, "Expected statement, got: %v", p.curr.kind)
	}
	return

}
parse_body :: proc(p: ^Parser) -> (ret: AstBody) {
	for p.curr.kind == .Var {
		append(&ret.decls, parse_var_declaration(p))
	}
	stmts: for {
		#partial switch p.curr.kind {
		case .Ident, .If, .While, .Return:
			append(&ret.stmts, parse_stmt(p))
		case:
			break stmts
		}
	}
	return
}
parse_var_declaration :: proc(p: ^Parser) -> (ret: ^AstVarDecl) {
	var_tok := expect_print(p, .Var)
	decl := ast_new(p.m, var_tok.pos, AstVarDecl)
	ret = decl
	ident := expect_print(p, .Ident)
	name := ast_new(p.m, ident.pos, AstIdent)
	name.tok = ident
	decl.name = name
	expect_print(p, .Colon)
	decl.type = parse_type(p)
	expect_print(p, .Semi)
	return
}
parse_declaration :: proc(p: ^Parser) -> (ret: ^AstDecl) {
	#partial switch p.curr.kind {
	case .Var:
		ret = parse_var_declaration(p)
	case .Func:
		func_tok := expect_print(p, .Func)
		decl := ast_new(p.m, func_tok.pos, AstFuncDecl)
		ret = decl
		ident := expect_print(p, .Ident)
		name := ast_new(p.m, ident.pos, AstIdent)
		name.tok = ident
		decl.name = name
		expect_print(p, .LParen)
		for p.curr.kind == .Ident {
			p_ident := expect_print(p, .Ident)
			p_name := ast_new(p.m, p_ident.pos, AstIdent)
			p_name.tok = p_ident
			expect_print(p, .Colon)
			p_type := parse_type(p)
			append(&decl.params, {p_name, p_type})
			if p.curr.kind != .Comma {
				break
			}
			advance_token(p)
		}
		expect_print(p, .RParen)
		if p.curr.kind == .Colon {
			expect_print(p, .Colon)
			decl.ret_type = parse_type(p)
		}
		decl.body = parse_body(p)
		expect_print(p, .End)
	case:
		tok := advance_token(p)
		syntax_error(&p.tok, tok.pos, "Unexpected token: %v", tok.kind)
	}
	return
}
parse :: proc(p: ^Parser, m: ^Module) {
	p.m = m
	for p.curr.kind != .EOF {
		decl := parse_declaration(p)
		if decl != nil {
			append(&m.decls, decl)
		} else {
			break
		}
		if p.tok.error_count > 0 {break}
	}
	expect_print(p, .EOF)

}
PROFILING :: true
when PROFILING {
	SCOPED_EVENT :: spall.SCOPED_EVENT
	spall_ctx: spall.Context
	@(thread_local)
	spall_buffer: spall.Buffer
	@(instrumentation_enter)
	spall_enter :: proc "contextless" (
		proc_address, call_site_return_address: rawptr,
		loc: runtime.Source_Code_Location,
	) {
		spall._buffer_begin(&spall_ctx, &spall_buffer, "", "", loc)
	}

	@(instrumentation_exit)
	spall_exit :: proc "contextless" (
		proc_address, call_site_return_address: rawptr,
		loc: runtime.Source_Code_Location,
	) {
		spall._buffer_end(&spall_ctx, &spall_buffer)
	}
}
main :: proc() {
	when PROFILING {
		spall_ctx = spall.context_create("trace_test.spall")
		defer spall.context_destroy(&spall_ctx)

		buffer_backing := make([]u8, spall.BUFFER_DEFAULT_SIZE)
		defer delete(buffer_backing)

		spall_buffer = spall.buffer_create(buffer_backing, u32(sync.current_thread_id()))
		defer spall.buffer_destroy(&spall_ctx, &spall_buffer)

		SCOPED_EVENT(&spall_ctx, &spall_buffer, #procedure)
	}
	arg := os.args[1]
	filename, _ := filepath.abs(arg)

	file, err := os.read_entire_file(filename, context.allocator)
	ensure(err == nil)
	p := Parser{}
	p.tok.data = string(file)
	p.tok.filename = filename
	p.tok.line = 1
	p.tok.curr_line_offset = -1
	p.tok.column = 1
	next_rune(&p.tok)
	advance_token(&p)
	m := Module{}
	m.src = p.tok.data
	m.filename = p.tok.filename
	parse(&p, &m)
	if p.tok.error_count > 0 {
		os.exit(1)
	}
	c := Checker{}
	checker_init(&c)
	check(&c, &m)
	if m.error_count > 0 {
		os.exit(1)
	}

	class_name := filepath.stem(filename)
	if !generate(&c, class_name, fmt.tprintf("%s.class", class_name)) {
		os.exit(1)
	}
	// print_module(&m)
}
import "base:intrinsics"
import "base:runtime"
import "core:fmt"
import "core:mem/"
import "core:mem/virtual"
import "core:os"
import "core:path/filepath"
import "core:prof/spall"
import "core:sync"
import "core:unicode/utf8"
