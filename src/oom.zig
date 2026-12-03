//! One rule for a failed allocation: the run ends.
//!
//! The interpreter cannot go on after an allocation fails. A value computed
//! without the memory it needed is a wrong value, and the language gives a
//! program no way to see or handle the failure. Hundreds of call sites catch an
//! error and turn it into a missing value, a blank, a 0 or "not found"; one of
//! them meeting `error.OutOfMemory` is a run that exits 0 with wrong outputs.
//!
//! So every allocator the interpreter uses comes from here, and each wraps its
//! backing allocator in `FailFast`: when an allocation fails and the CLI has set
//! `handler`, the handler runs at once and ends the process (main.zig prints
//! `ERROR: OutOfMemory` and exits 2). The error never returns to a caller, so no
//! `catch` anywhere can swallow it. Without a handler (unit tests, the wasm
//! build) a failed allocation returns null as usual and the error propagates.
//!
//! Only `alloc` failing is a failure. A `resize` that answers false or a
//! `remap` that answers null is a normal answer: the caller then allocates.

const std = @import("std");
const builtin = @import("builtin");
const Allocator = std.mem.Allocator;
const Alignment = std.mem.Alignment;

/// Set once by the CLI before the program runs. Must not return.
pub var handler: ?*const fn () noreturn = null;

/// Called by `FailFast` on a failed allocation.
pub fn failed() void {
    if (handler) |h| h();
}

/// For a site that cannot return the error (a leaf whose many callers return
/// a plain value): end the run as a failed allocation does, and where no
/// handler is set (tests, wasm) panic. Loud either way; never a made-up value.
pub fn unrecoverable() noreturn {
    failed();
    @panic("out of memory");
}

pub const FailFast = struct {
    child: Allocator,

    pub fn allocator(self: *FailFast) Allocator {
        return .{ .ptr = self, .vtable = &vtable };
    }

    const vtable: Allocator.VTable = .{ .alloc = alloc, .resize = resize, .remap = remap, .free = free };

    fn alloc(ctx: *anyopaque, len: usize, alignment: Alignment, ret_addr: usize) ?[*]u8 {
        const self: *FailFast = @ptrCast(@alignCast(ctx));
        if (self.child.rawAlloc(len, alignment, ret_addr)) |p| return p;
        failed();
        return null;
    }
    fn resize(ctx: *anyopaque, memory: []u8, alignment: Alignment, new_len: usize, ret_addr: usize) bool {
        const self: *FailFast = @ptrCast(@alignCast(ctx));
        return self.child.rawResize(memory, alignment, new_len, ret_addr);
    }
    fn remap(ctx: *anyopaque, memory: []u8, alignment: Alignment, new_len: usize, ret_addr: usize) ?[*]u8 {
        const self: *FailFast = @ptrCast(@alignCast(ctx));
        return self.child.rawRemap(memory, alignment, new_len, ret_addr);
    }
    fn free(ctx: *anyopaque, memory: []u8, alignment: Alignment, ret_addr: usize) void {
        const self: *FailFast = @ptrCast(@alignCast(ctx));
        self.child.rawFree(memory, alignment, ret_addr);
    }
};

const is_wasm = builtin.target.cpu.arch.isWasm();

var page_state: FailFast = .{ .child = if (is_wasm) std.heap.wasm_allocator else std.heap.page_allocator };
/// Whole pages: the backing of every arena (the run's, and the module arenas of
/// the PRX registry, the SCL handle table, the format index, the executor).
pub const page: Allocator = .{ .ptr = &page_state, .vtable = &FailFast.vtable };

/// A recycling general-purpose allocator for small long-lived blocks that are
/// freed one by one (macro variables, HASHING_* contexts). SmpAllocator needs a
/// threaded target, so the single-threaded wasm build uses wasm_allocator.
var general_state: FailFast = .{ .child = if (is_wasm) std.heap.wasm_allocator else std.heap.smp_allocator };
pub const general: Allocator = .{ .ptr = &general_state, .vtable = &FailFast.vtable };

const t = std.testing;

test "FailFast passes a successful allocation through and returns null without a handler" {
    var failing = std.testing.FailingAllocator.init(t.allocator, .{ .fail_index = 1 });
    var ff: FailFast = .{ .child = failing.allocator() };
    const a = ff.allocator();
    const first = try a.alloc(u8, 16);
    defer a.free(first);
    try t.expectEqual(@as(usize, 16), first.len);
    // The second allocation fails; with no handler set it is an ordinary error.
    try t.expect(handler == null);
    try t.expectError(error.OutOfMemory, a.alloc(u8, 16));
}

test "both allocators the interpreter uses are wrapped" {
    // An allocator left unwrapped is one whose failure a catch can swallow.
    try t.expect(page.vtable == &FailFast.vtable);
    try t.expect(general.vtable == &FailFast.vtable);
}

