package rexcode_jvm

import "core:rexcode/ir"

// =============================================================================
// SECTION: Module  (the JVM bytecode module -- ir.Module STACK core)
// =============================================================================
//
// Mirrors `rexcode/ir/wasm/module.odin`: `using base: ir.Module` embeds the
// shared core so `m.functions`, `m.globals`, `m.types`, etc. read straight
// through. JVM bytecode carries `dataflow = .STACK`.

Module :: struct {
	using base:    ir.Module,
	major_version: u16,
	minor_version: u16,
}

@(require_results)
make_module :: proc(allocator := context.allocator) -> Module {
	m: Module
	m.base.dataflow = .STACK
	symbol_table_init(&m.base.symbols, .EXTERNAL, allocator)
	return m
}

module_destroy :: proc(m: ^Module, allocator := context.allocator) {
	for fn in m.base.functions {
		for blk in fn.blocks {
			for op in blk.ops {
				delete(op.operands, allocator)
			}
			delete(blk.ops, allocator)
		}
		delete(fn.blocks, allocator)
	}
	delete(m.base.functions, allocator)
	symbol_table_destroy(&m.base.symbols)
	m^ = {}
}
