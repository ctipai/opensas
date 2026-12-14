//! A Dataset — an ordered list of observations with a named column schema.
//!
//! Where the PDV (pdv.zig) is the *one* row the executor is currently building,
//! a `Dataset` is the persisted result: the rows an `output` produced, or the
//! prior table a `set` reads back. The schema is an ordered `Column` list (name
//! + type); every row is a `[]Value` aligned to that schema by index.
//!
//! Ownership is the point of this type. A row snapshotted from a PDV must not
//! alias the PDV's cells — the next iteration overwrites them. So `appendRow`
//! copies: numerics by value, char bytes duped into the Dataset's arena. After
//! `appendRow` the row is fully independent of whatever produced it.
//!
//! Arena-backed and read-mostly: build it by adding columns then appending
//! rows; read it via `columns`/`rows` (or the `indexOf`/`row` accessors). A
//! *library* of named datasets (for `set a b;`) is the executor's map, not this
//! type — one `Dataset` is one table.

const std = @import("std");
const builtin = @import("builtin");
const oom = @import("oom.zig");
const Value = @import("value.zig").Value;
const VarType = @import("pdv.zig").VarType;

var g_next_uid_wasm: u64 = 1;
var g_next_uid_atomic: std.atomic.Value(u64) = .init(1);

fn nextUid() u64 {
    if (builtin.target.cpu.arch.isWasm()) {
        const id = g_next_uid_wasm;
        g_next_uid_wasm += 1;
        return id;
    }
    return g_next_uid_atomic.fetchAdd(1, .monotonic);
}

/// `format` is the display format a `format` statement attached to this
/// variable (null = default rendering); PROC PRINT applies it. Optional +
/// defaulted so it's backward-compatible with the frozen M0.3 contract.
pub const Column = struct { name: []const u8, type: VarType, format: ?[]const u8 = null, informat: ?[]const u8 = null, label: ?[]const u8 = null, len: ?usize = null };

pub const SortedKey = struct { name: []const u8, desc: bool };

pub const Dataset = struct {
    arena: std.mem.Allocator,
    /// When non-null, this Dataset owns a private ArenaAllocator holding its
    /// schema, rows, cell strings, and metadata. `deinit()` frees the entire
    /// arena in one shot. Null for externally-owned datasets (e.g. unit-test
    /// arenas or temporary shallow views), in which case `deinit()` is a no-op.
    owned_arena: ?*std.heap.ArenaAllocator = null,
    /// Monotonic identity for ABA-safe tracking in external tables (SQL
    /// constraints, SCL open handles) once freed dataset addresses are reused.
    uid: u64 = 0,
    /// True when preloaded from disk as an unmodified read-only input; cleared
    /// on in-place mutation so end-of-run persistence writes mutated members
    /// without relying on a stale pointer table.
    from_disk_ro: bool = false,
    name: []const u8,
    columns: std.ArrayList(Column),
    rows: std.ArrayList([]const Value),
    label: ?[]const u8 = null, // dataset label (PROC DATASETS MODIFY (LABEL=)) — BUG-datasetsstrip
    /// Data set TYPE= attribute (STAT-DATASET-001, S154 pp.10880-10881), stored
    /// uppercase; null = an ordinary data set (ATTRC TYPE and the CONTENTS
    /// "Data Set Type" are blank). Set by the TYPE= output data set option or by
    /// a procedure writing a special data set; a DATA step SET never copies it.
    ds_type: ?[]const u8 = null,
    sortseq_linguistic: ?bool = null, // PROC SORT collation for later BY verification; null = unknown/use current system default
    /// PROC SORT's record of how it left the member (CONTENTS OUT= SORTED,
    /// SORTEDBY, NODUPKEY, NODUPREC): the BY variables in order, null when the
    /// member was not written by PROC SORT. A DATA step copy never has it;
    /// PROC APPEND clears it (SAS 9.4 runs).
    sorted_by: ?[]const SortedKey = null,
    sorted_nodupkey: bool = false,
    sorted_noduprec: bool = false,

    pub fn init(arena: std.mem.Allocator, name: []const u8) Dataset {
        return .{ .arena = arena, .uid = nextUid(), .name = name, .columns = .empty, .rows = .empty };
    }

    /// Allocate a self-contained Dataset backed by its own ArenaAllocator on
    /// `backing`. Everything written via `ds.arena` (columns, rows, char bytes,
    /// metadata) is released in full when `ds.deinit()` runs.
    pub fn createOwned(backing: std.mem.Allocator, name: []const u8) !*Dataset {
        const ar = try backing.create(std.heap.ArenaAllocator);
        ar.* = std.heap.ArenaAllocator.init(backing);
        errdefer {
            ar.deinit();
            backing.destroy(ar);
        }
        const a = ar.allocator();
        const ds = try a.create(Dataset);
        ds.* = .{
            .arena = a,
            .owned_arena = ar,
            .uid = nextUid(),
            .name = try a.dupe(u8, name),
            .columns = .empty,
            .rows = .empty,
        };
        return ds;
    }

    /// Deep-copy `src` (schema, rows, char bytes, and all metadata) into a
    /// freshly owned Dataset backed by `backing`.
    pub fn cloneOwned(backing: std.mem.Allocator, src: *const Dataset) !*Dataset {
        const ds = try createOwned(backing, src.name);
        errdefer ds.deinit();
        ds.from_disk_ro = src.from_disk_ro;
        ds.sortseq_linguistic = src.sortseq_linguistic;
        ds.sorted_nodupkey = src.sorted_nodupkey;
        ds.sorted_noduprec = src.sorted_noduprec;
        if (src.label) |l| ds.label = try ds.arena.dupe(u8, l);
        if (src.ds_type) |dt| ds.ds_type = try ds.arena.dupe(u8, dt);
        if (src.sorted_by) |sb| {
            const sk = try ds.arena.alloc(SortedKey, sb.len);
            for (sb, sk) |s, *d| d.* = .{ .name = try ds.arena.dupe(u8, s.name), .desc = s.desc };
            ds.sorted_by = sk;
        }
        for (src.columns.items) |c| _ = try ds.addColumnLike(c.name, c);
        try ds.rows.ensureTotalCapacity(ds.arena, src.rows.items.len);
        for (src.rows.items) |r| try ds.appendRow(r);
        return ds;
    }

    /// Release this Dataset's private arena if it owns one. Safe no-op for
    /// externally-owned datasets. The Dataset pointer itself lives inside its
    /// owned arena and must not be dereferenced after `deinit()`.
    pub fn deinit(self: *Dataset) void {
        const ar = self.owned_arena orelse return;
        const backing = ar.child_allocator;
        ar.deinit();
        backing.destroy(ar);
    }

    /// Rename this dataset, duping `name` into its own arena.
    pub fn setName(self: *Dataset, name: []const u8) !void {
        self.name = try self.arena.dupe(u8, name);
    }

    /// Append a column to the schema (order = column order). Returns its index.
    pub fn addColumn(self: *Dataset, name: []const u8, t: VarType) !usize {
        const owned = try self.arena.dupe(u8, name);
        try self.columns.append(self.arena, .{ .name = owned, .type = t });
        return self.columns.items.len - 1;
    }

    /// Append a column copying `src`'s attributes (format/informat/label/len)
    /// under `name` — which may differ from `src.name` (e.g. a SQL join
    /// requalification). Keeps an output column's attached format alive across
    /// the copy (GH#49). Returns its index.
    pub fn addColumnLike(self: *Dataset, name: []const u8, src: Column) !usize {
        const idx = try self.addColumn(name, src.type);
        self.columns.items[idx].format = if (src.format) |f| try self.arena.dupe(u8, f) else null;
        self.columns.items[idx].informat = if (src.informat) |inf| try self.arena.dupe(u8, inf) else null;
        self.columns.items[idx].label = if (src.label) |l| try self.arena.dupe(u8, l) else null;
        self.columns.items[idx].len = src.len;
        return idx;
    }

    /// Attach a display `format` to a column by name (no-op if absent).
    pub fn setFormat(self: *Dataset, name: []const u8, fmt: []const u8) void {
        if (self.indexOf(name)) |i| self.columns.items[i].format = self.arena.dupe(u8, fmt) catch oom.unrecoverable();
    }

    /// Attach a read `informat` to a column by name (no-op if absent).
    pub fn setInformat(self: *Dataset, name: []const u8, inf: []const u8) void {
        if (self.indexOf(name)) |i| self.columns.items[i].informat = self.arena.dupe(u8, inf) catch oom.unrecoverable();
    }

    /// Attach a variable `label` to a column by name (no-op if absent).
    pub fn setLabel(self: *Dataset, name: []const u8, label: []const u8) void {
        if (self.indexOf(name)) |i| self.columns.items[i].label = self.arena.dupe(u8, label) catch oom.unrecoverable();
    }

    /// Record a char column's declared length (LENGTH statement) by name.
    pub fn setLen(self: *Dataset, name: []const u8, len: usize) void {
        if (self.indexOf(name)) |i| self.columns.items[i].len = len;
    }

    /// Index of a column by case-insensitive name, or null.
    pub fn indexOf(self: *const Dataset, name: []const u8) ?usize {
        for (self.columns.items, 0..) |c, i| {
            if (std.ascii.eqlIgnoreCase(c.name, name)) return i;
        }
        return null;
    }

    /// Append one observation. `values` must align to the schema (one per
    /// column, in order); char bytes are duped so the row outlives its source.
    pub fn appendRow(self: *Dataset, values: []const Value) !void {
        std.debug.assert(values.len == self.columns.items.len);
        const cells = try self.arena.alloc(Value, values.len);
        for (values, 0..) |v, i| {
            cells[i] = switch (v) {
                .num => v,
                .str => |s| .{ .str = try self.arena.dupe(u8, s) },
            };
        }
        try self.rows.append(self.arena, cells);
    }

    pub fn rowCount(self: *const Dataset) usize {
        return self.rows.items.len;
    }

    /// The i-th observation, aligned to `columns`.
    pub fn row(self: *const Dataset, i: usize) []const Value {
        return self.rows.items[i];
    }
};

test "build schema, append rows, read back" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var ds = Dataset.init(arena.allocator(), "work.people");

    _ = try ds.addColumn("Name", .char);
    _ = try ds.addColumn("Age", .num);
    try std.testing.expectEqual(@as(usize, 1), ds.indexOf("age").?); // case-insensitive

    try ds.appendRow(&.{ .{ .str = "Ann" }, .{ .num = 30 } });
    try ds.appendRow(&.{ .{ .str = "Bo" }, Value.missing });

    try std.testing.expectEqual(@as(usize, 2), ds.rowCount());
    try std.testing.expectEqualStrings("Ann", ds.row(0)[ds.indexOf("Name").?].str);
    try std.testing.expectEqual(@as(f64, 30), ds.row(0)[1].num);
    try std.testing.expect(ds.row(1)[1].isMissing());
}

test "appended row owns its char bytes (survives source mutation)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var ds = Dataset.init(a, "work.t");
    _ = try ds.addColumn("s", .char);

    // a mutable buffer standing in for a PDV cell that gets overwritten
    var buf = [_]u8{ 'h', 'i' };
    try ds.appendRow(&.{.{ .str = &buf }});
    buf = [_]u8{ 'y', 'o' }; // clobber the source after snapshotting

    try std.testing.expectEqualStrings("hi", ds.row(0)[0].str); // dataset kept its own copy
}
