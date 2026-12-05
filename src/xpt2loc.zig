//! %XPT2LOC (D-038): a model of SAS's published autocall macro (Usage Note
//! 46944, `xpt2loc.sas` with `xptcommn.sas`), which reads a version 5 or 8
//! transport file into a library. The macro walks the file one 80-byte
//! record at a time in one DATA step, writes a DATA step for each member it
//! wants, and runs them. This module walks the records the same way and
//! builds the data sets those steps would build. Line numbers in comments
//! are the macro's (`fusion_46944_9_xpt2loc.sas.txt`).
//!
//! Where opensas does not do what the source does, the comment says so and
//! D-038 names the difference with its reason.
const std = @import("std");
const Dataset = @import("dataset.zig").Dataset;
const Value = @import("value.zig").Value;
const xport = @import("xport.zig");

pub const Error = error{OutOfMemory};

/// What MEMLIST= selects (`%make_memwant_fmt`): every member, or the members
/// whose upper-case names are listed (each at most 32 characters, as the
/// format's `start $32` holds them).
pub const Wanted = struct {
    all: bool = false,
    names: []const []const u8 = &.{},
    /// A name holds an odd run of double quotes: the macro writes it into
    /// `start=upcase(left("<name>"))`, where that ends the string early, a
    /// syntax error, and reads nothing. An even run is a string's doubled
    /// quote: one `"` in the name.
    odd_quote: bool = false,

    fn wants(self: Wanted, memname: []const u8) bool {
        if (self.all) return true;
        for (self.names) |n| if (eqBlankPadded(n, memname)) return true;
        return false;
    }
};

/// `%make_memwant_fmt(memlist)` (xptcommn.sas, attachment 10), character
/// by character as the macro reads it: a quote starts a quoted part, the
/// other quote inside it is text, a doubled quote is one quote, an N right
/// after the closing quote ends a name literal, and a blank outside quotes
/// ends a name. Only the space is a blank (`%trim`); a tab, CR or LF is part
/// of a name. Each name is upper-cased and left-aligned in 32 characters.
/// `_ALL_` (the whole name as accumulated, with the blank that ended it)
/// selects every member. An empty list names nothing: the CNTLIN step's
/// implicit OUTPUT writes one row, start=' ', so only a blank member name is
/// wanted, and OTHER='N' (the fix's second step) leaves every other out.
pub fn parseMemlist(a: std.mem.Allocator, ml: []const u8) Error!Wanted {
    var w: Wanted = .{};
    var names: std.ArrayList([]const u8) = .empty;
    var memname: std.ArrayList(u8) = .empty;
    var quote: u8 = 0;
    var escape = false;
    var endlit = false;
    var any = false;
    for (ml, 0..) |c, i| {
        var append = false;
        if (c == '"' or c == '\'') {
            if (escape) {
                escape = false;
            } else if (quote == 0) {
                quote = c;
            } else if (c != quote) {
                append = true;
            } else if (i + 1 < ml.len and ml[i + 1] == c) {
                escape = true;
                append = true;
            } else {
                quote = 0;
                if (i + 1 < ml.len and (ml[i + 1] == 'n' or ml[i + 1] == 'N')) endlit = true;
            }
        } else if (endlit) {
            endlit = false;
        } else append = true;
        if (append) try memname.append(a, c);
        // %length(%trim(&memname)) ne 0 and %length(%trim(&c))=0
        const trimmed = std.mem.trimEnd(u8, memname.items, " ");
        if ((trimmed.len != 0 and c == ' ' and quote == 0) or i == ml.len - 1) {
            // %if "%upcase(&memname)"="_ALL_": the name as accumulated,
            // with an appended blank if the blank ended it
            if (std.ascii.eqlIgnoreCase(memname.items, "_all_")) {
                w.all = true;
            } else {
                // start=upcase(left("&memname.")), a $32 variable: inside
                // the string literal `""` is one `"`, and a lone `"` ends it
                var value: std.ArrayList(u8) = .empty;
                var q: usize = 0;
                while (q < memname.items.len) : (q += 1) {
                    if (memname.items[q] != '"') {
                        try value.append(a, memname.items[q]);
                    } else if (q + 1 < memname.items.len and memname.items[q + 1] == '"') {
                        try value.append(a, '"');
                        q += 1;
                    } else w.odd_quote = true;
                }
                const left = std.mem.trimStart(u8, value.items, " ");
                const up = try a.alloc(u8, @min(left.len, 32));
                for (up, 0..) |*o, k| o.* = std.ascii.toUpper(left[k]);
                try names.append(a, std.mem.trimEnd(u8, up, " "));
            }
            any = true;
            memname.clearRetainingCapacity();
        }
    }
    // no explicit OUTPUT ran: the implicit one writes start=' '
    if (!any) try names.append(a, "");
    w.names = names.items;
    return w;
}

fn eqBlankPadded(want: []const u8, memname: []const u8) bool {
    // put(upcase(memname),$memwant.): character format values compare with
    // trailing blanks ignored; `want` is already upper case
    const m = std.mem.trimEnd(u8, memname, " ");
    if (m.len != want.len) return false;
    for (m, want) |x, y| if (std.ascii.toUpper(x) != y) return false;
    return true;
}

pub const Result = struct {
    /// The data sets made, in the file's order: each member wanted and read
    /// whole before the first error.
    members: []*Dataset,
    /// Why reading stopped, when it did: the ERROR text (rc 1).
    err: ?[]const u8 = null,
};

const Var = struct {
    is_char: bool,
    len: usize, // the NAMESTR length: the INPUT width
    name: []const u8,
    label: ?[]const u8 = null,
    format: ?[]const u8 = null,
    informat: ?[]const u8 = null,
};

const Member = struct {
    name: []const u8,
    label: []const u8,
    vars: std.ArrayList(Var) = .empty,
    lrecl: usize = 0,
    firstobs: ?usize = null, // byte offset of the data
    data_end: ?usize = null, // the next member's MEMBER header, if one follows
    nobs: ?i128 = null, // the stated or computed count
    has_obs: bool = false,
    frac: bool = false, // a stated count with a fraction: the step never stops
    bad: ?[]const u8 = null, // a reason the generated step would fail
};

const Type = enum { none, desc, name, labl, lab9, data, skip, head };

fn header(buf: []const u8, kind: []const u8) bool {
    // buffer=:'HEADER RECORD*******<kind> HEADER RECORD!!!!!!!' (48 bytes)
    var want: [48]u8 = undefined;
    _ = std.fmt.bufPrint(&want, "HEADER RECORD*******{s: <8}HEADER RECORD!!!!!!!", .{kind}) catch unreachable;
    return std.mem.eql(u8, buf[0..48], &want);
}

/// A number field read as the macro's `w.` / BESTw. informat reads the forms
/// a writer puts there: blanks around an optional sign, digits, and an
/// optional decimal point with digits. Null for anything else (SAS reads a
/// few more forms, such as an exponent; D-038 names that).
fn readNum(field: []const u8) ?f64 {
    const s = std.mem.trim(u8, field, " ");
    if (s.len == 0) return null;
    var i: usize = 0;
    if (s[0] == '-' or s[0] == '+') i = 1;
    var digits: usize = 0;
    var dot = false;
    while (i < s.len) : (i += 1) {
        if (s[i] >= '0' and s[i] <= '9') {
            digits += 1;
        } else if (s[i] == '.' and !dot) {
            dot = true;
        } else return null;
    }
    if (digits == 0) return null;
    return std.fmt.parseFloat(f64, s) catch null;
}

/// substr(buffer, from+1, len) of a buffer that may be shorter: what lies
/// inside it.
fn substrOf(buf: []const u8, from: usize, len: usize) []const u8 {
    if (from >= buf.len) return "";
    return buf[from..@min(buf.len, from + len)];
}

/// A value assigned to a $n variable keeps its first n bytes.
fn cut(s: []const u8, n: usize) []const u8 {
    return s[0..@min(s.len, n)];
}

fn be16(b: []const u8) usize {
    return (@as(usize, b[0]) << 8) | b[1];
}

/// A SAS name under VALIDVARNAME=V7 / VALIDMEMNAME=COMPAT: a letter or
/// underscore, then letters, digits and underscores, 32 at most. The macro
/// writes any other name as a name literal or as it is, and the generated
/// step then fails (D-038).
fn validName(n: []const u8) bool {
    if (n.len == 0 or n.len > 32) return false;
    if (!(std.ascii.isAlphabetic(n[0]) or n[0] == '_')) return false;
    for (n) |c| if (!(std.ascii.isAlphanumeric(c) or c == '_')) return false;
    return true;
}

/// The format text the macro writes for a NAMESTR's name, width and
/// decimals (lines 291-299): a `$` in front for a character variable whose
/// name lacks one, the width if not zero, a period, the decimals if not zero.
fn fmtText(a: std.mem.Allocator, is_char: bool, name8: []const u8, w: usize, d: usize) Error!?[]const u8 {
    const nm = std.mem.trimEnd(u8, name8, " ");
    if (nm.len == 0 and w == 0 and d == 0) return null;
    var out: std.ArrayList(u8) = .empty;
    if (is_char and !(nm.len > 0 and nm[0] == '$')) try out.append(a, '$');
    try out.appendSlice(a, nm);
    if (w != 0) try out.print(a, "{d}", .{w});
    try out.append(a, '.');
    if (d != 0) try out.print(a, "{d}", .{d});
    return out.items;
}

const Walk = struct {
    a: std.mem.Allocator,
    bytes: []const u8,
    end: usize, // the whole 80-byte records (D-038: a cut last record is not read)
    pos: usize = 0,
    v6comp: bool = false,
    members: std.ArrayList(Member) = .empty,
    cur: ?usize = null, // the member the name/label/data records belong to
    nobs: ?i128 = null, // retained across members, as in the macro
    lastrec: [80]u8 = [_]u8{' '} ** 80,
    damaged: ?[]const u8 = null,
    pending: ?f64 = null, // the count of the last NAMESTR or LABELV8/9 header
    frac: bool = false,

    fn get(self: *Walk, l: usize) ?[]const u8 {
        if (l > self.end - self.pos) return null;
        const s = self.bytes[self.pos .. self.pos + l];
        self.pos += l;
        return s;
    }

    fn skipPad(self: *Walk, used: usize) bool {
        const l = used % 80;
        if (l == 0) return true;
        return self.get(80 - l) != null;
    }

    /// fobslobs (lines 186-207) for the last wanted member: its data starts
    /// at its firstobs and ends `records` records later; without a count the
    /// count is the records' bytes over the record length, less the blank
    /// records the source finds at the end of the last 80-byte record.
    fn fobslobs(self: *Walk, records: i128) void {
        const mi = self.cur orelse return;
        const m = &self.members.items[mi];
        if (m.firstobs == null) return;
        if (self.nobs == null and m.lrecl > 0) {
            var n: i128 = @divFloor(records * 80, @as(i128, @intCast(m.lrecl)));
            if (m.lrecl < 80) {
                const lr: i128 = @intCast(m.lrecl);
                var j: i128 = @mod(n * lr, 80);
                if (j == 0) j = 80;
                j = j + 1 - lr;
                while (j >= 1) : (j -= lr) {
                    const s: usize = @intCast(j - 1);
                    const piece = self.lastrec[s .. s + m.lrecl];
                    // substr(lastrec,j,lrecl) ne ' ': only blanks are blank
                    if (std.mem.indexOfNone(u8, piece, " ") != null) break;
                    n -= 1;
                }
            }
            self.nobs = n;
        }
        m.nobs = self.nobs;
    }

    fn run(self: *Walk, wanted: Wanted) Error!void {
        var typ: Type = .none;
        while (true) {
            switch (typ) {
                .name => {
                    try self.names();
                    if (self.damaged != null) return;
                    typ = .none;
                    continue;
                },
                .desc => {
                    typ = try self.desc(wanted);
                    if (self.damaged != null) return;
                    continue;
                },
                .labl, .lab9 => {
                    try self.labels(typ == .lab9);
                    if (self.damaged != null) return;
                    typ = .none;
                    continue;
                },
                .data => {
                    // process_data_record: the data start after the OBS header
                    if (self.cur) |mi| {
                        const m = &self.members.items[mi];
                        if (m.has_obs) {
                            // a second OBS header in one member: the macro
                            // writes a second INPUT statement (D-038)
                            m.bad = "a member has two OBS headers";
                        }
                        m.has_obs = true;
                        m.firstobs = self.pos;
                    }
                    typ = .none;
                },
                else => {},
            }
            const buf = self.get(80) orelse break; // atend
            if (header(buf, "MEMBER") or header(buf, "MEMBV8")) {
                typ = .none;
                if (self.cur) |mi| {
                    const m = &self.members.items[mi];
                    if (m.firstobs != null and m.data_end == null) m.data_end = self.pos - 80;
                }
            } else if (header(buf, "DSCRPTR")) {
                typ = .desc;
            } else if (typ == .skip) {
                continue;
            } else if (header(buf, "DSCPTV8")) {
                typ = .desc;
            } else if (header(buf, "NAMESTR") or header(buf, "NAMSTV8")) {
                typ = .name;
                self.pending = readNum(buf[52..58]);
            } else if (header(buf, "LABELV8") or header(buf, "LABELV9")) {
                typ = if (header(buf, "LABELV9")) .lab9 else .labl;
                self.pending = readNum(buf[48..60]);
            } else if (header(buf, "OBS") or header(buf, "OBSV8")) {
                // substr(buffer,49,15) ne '000000000000000'
                if (!std.mem.eql(u8, buf[48..63], "0" ** 15)) {
                    const v = readNum(buf[48..63]);
                    self.nobs = if (v) |x| (if (@abs(x) < 1e30) @as(i128, @intFromFloat(@trunc(x))) else null) else null;
                    self.frac = if (v) |x| x != @trunc(x) else false;
                } else {
                    self.nobs = null;
                    self.frac = false;
                }
                if (self.cur) |mi| self.members.items[mi].frac = self.frac;
                typ = .data;
            } else if (header(buf, "LIBRARY")) {
                typ = .head;
                self.v6comp = true;
            } else if (header(buf, "LIBV8")) {
                typ = .head;
            } else {
                @memcpy(&self.lastrec, buf);
            }
        }
        // atend: the records from firstobs to the last one
        if (self.cur) |mi| {
            const m = self.members.items[mi];
            if (m.firstobs) |f| self.fobslobs(@as(i128, @intCast(self.end / 80)) - @as(i128, @intCast(f / 80)));
        }
    }

    fn desc(self: *Walk, wanted: Wanted) Error!Type {
        // the records before this member's MEMBER header
        if (self.cur) |mi| {
            const m = self.members.items[mi];
            if (m.firstobs) |f| self.fobslobs(@as(i128, @intCast((self.pos - 160) / 80)) - @as(i128, @intCast(f / 80)));
        }
        const d = self.get(160) orelse {
            self.damaged = "the file ends inside a member's descriptor";
            return .none;
        };
        const raw = if (self.v6comp) d[8..16] else d[8..40];
        const memname = std.mem.trimEnd(u8, raw, " ");
        if (!wanted.wants(memname)) return .skip;
        // a member wanted before this one with no OBS header: its generated
        // step has no INPUT statement (D-038)
        if (self.cur) |mi| {
            if (!self.members.items[mi].has_obs) self.members.items[mi].bad = "a member has no OBS header";
        }
        try self.members.append(self.a, .{
            .name = memname,
            .label = std.mem.trimEnd(u8, d[112..152], " "),
        });
        self.cur = self.members.items.len - 1;
        const m = &self.members.items[self.cur.?];
        if (!validName(memname)) m.bad = "a member name is not a SAS name";
        return .none;
    }

    fn names(self: *Walk) Error!void {
        const nv = self.pending orelse {
            self.damaged = "a NAMESTR header holds no variable count";
            return;
        };
        const mi = self.cur;
        var lrecl: usize = 0;
        var used: usize = 0;
        var i: f64 = 1;
        while (i <= nv) : (i += 1) {
            const b = self.get(140) orelse {
                self.damaged = "the file ends inside the NAMESTR records";
                return;
            };
            used += 140;
            const vartype = be16(b[0..2]);
            const length = be16(b[4..6]);
            var name: []const u8 = std.mem.trimEnd(u8, b[8..16], " ");
            const label40 = b[16..56];
            const format8 = b[56..64];
            const formatl = be16(b[64..66]);
            const formatd = be16(b[66..68]);
            const informat8 = b[72..80];
            const informl = be16(b[80..82]);
            const informd = be16(b[82..84]);
            var label_len: usize = std.mem.trimEnd(u8, label40, " ").len;
            var fmtname_len: usize = 0;
            var infmtname_len: usize = 0;
            if (!self.v6comp) {
                name = std.mem.trimEnd(u8, b[88..120], " ");
                label_len = be16(b[120..122]);
                fmtname_len = be16(b[122..124]);
                infmtname_len = be16(b[124..126]);
            }
            lrecl += length;
            const m = if (mi) |x| &self.members.items[x] else continue;
            const is_char = vartype == 2;
            var v: Var = .{ .is_char = is_char, .len = length, .name = name };
            if (fmtname_len <= 8) v.format = try fmtText(self.a, is_char, format8, formatl, formatd);
            if (infmtname_len <= 8) v.informat = try fmtText(self.a, is_char, informat8, informl, informd);
            // line 314: if 0<label_len<=40 then link quote_label
            if (label_len > 0 and label_len <= 40) {
                const l = std.mem.trimEnd(u8, label40, " ");
                if (l.len > 0) v.label = l;
            }
            if (m.bad == null) {
                if (!validName(name)) m.bad = "a variable name is not a SAS name";
                if (is_char and (length == 0 or length > 32767)) m.bad = "a character variable's length is not 1 to 32767";
                if (!is_char and (length < 2 or length > 8)) m.bad = "a numeric variable's length is not 2 to 8";
                // a type other than 1 or 2: `length X 8;` (numeric) and
                // `input X $ASCIIw.`, which the generated step refuses
                if (vartype != 1 and vartype != 2) m.bad = "a variable's type is neither 1 (numeric) nor 2 (character)";
                for (m.vars.items) |o| if (std.ascii.eqlIgnoreCase(o.name, name)) {
                    m.bad = "two variables have one name";
                };
            }
            try m.vars.append(self.a, v);
        }
        if (mi) |x| self.members.items[x].lrecl = lrecl;
        if (!self.skipPad(used)) self.damaged = "the file ends inside the NAMESTR records";
    }

    fn labels(self: *Walk, v9: bool) Error!void {
        const n = self.pending orelse {
            self.damaged = "a LABELV8 or LABELV9 header holds no count";
            return;
        };
        var used: usize = 0;
        var i: f64 = 1;
        const hl: usize = if (v9) 10 else 6;
        while (i <= n) : (i += 1) {
            const h = self.get(hl) orelse {
                self.damaged = "the file ends inside the LABELV8 or LABELV9 records";
                return;
            };
            const name_len = be16(h[2..4]);
            const label_len = be16(h[4..6]);
            const fl = if (v9) be16(h[6..8]) else 0;
            const il = if (v9) be16(h[8..10]) else 0;
            const body = self.get(name_len + label_len + fl + il) orelse {
                self.damaged = "the file ends inside the LABELV8 or LABELV9 records";
                return;
            };
            used += hl + body.len;
            const mi = self.cur orelse continue;
            const m = &self.members.items[mi];
            // getbytes fills `buffer`, a $512 variable: bytes past 512 are
            // lost. Then name=substr(buffer,1,name_len) into a $32 variable,
            // label into a $256 one, format and informat into $50 ones.
            const buf = body[0..@min(body.len, 512)];
            const name = std.mem.trimEnd(u8, cut(substrOf(buf, 0, name_len), 32), " ");
            const label = std.mem.trimEnd(u8, cut(substrOf(buf, name_len, label_len), 256), " ");
            const format = std.mem.trimEnd(u8, cut(substrOf(buf, name_len + label_len, fl), 50), " ");
            const informat = std.mem.trimEnd(u8, cut(substrOf(buf, name_len + label_len + fl, il), 50), " ");
            // the entry labels the variable of its NAME (LABEL, FORMAT and
            // INFORMAT statements on that name); an entry whose name no
            // variable has is not applied (D-038)
            for (m.vars.items) |*v| {
                if (!std.ascii.eqlIgnoreCase(v.name, name)) continue;
                if (label.len > 0) v.label = label;
                if (format.len > 0) v.format = format;
                if (informat.len > 0) v.informat = informat;
            }
        }
        if (!self.skipPad(used)) self.damaged = "the file ends inside the LABELV8 or LABELV9 records";
    }
};

/// Read the members of `bytes` that `wanted` names, as %XPT2LOC does.
pub fn readLibrary(a: std.mem.Allocator, bytes: []const u8, wanted: Wanted) Error!Result {
    var w: Walk = .{ .a = a, .bytes = bytes, .end = bytes.len / 80 * 80 };
    try w.run(wanted);
    var out: std.ArrayList(*Dataset) = .empty;
    for (w.members.items, 0..) |*m, k| {
        const last = k + 1 == w.members.items.len;
        if (m.bad) |why| return .{ .members = out.items, .err = why };
        if (!m.has_obs) {
            return .{ .members = out.items, .err = if (last and w.damaged != null) w.damaged.? else "a member has no OBS header" };
        }
        const ds = try a.create(Dataset);
        ds.* = Dataset.init(a, m.name);
        if (m.label.len > 0) ds.label = m.label;
        for (m.vars.items) |v| {
            _ = try ds.addColumn(v.name, if (v.is_char) .char else .num);
            // length statement: a numeric of length 2 is 3 (line 289)
            ds.setLen(v.name, if (!v.is_char and v.len == 2) 3 else v.len);
            if (v.format) |f| ds.setFormat(v.name, f);
            if (v.informat) |f| ds.setInformat(v.name, f);
            if (v.label) |l| ds.setLabel(v.name, l);
        }
        // the generated step: `if _n_=1 then input @firstobs @; input ...
        // @@; output; if _n_=nobs then stop;` over the rest of the file: a
        // count over the records there reads every record to the end of the
        // file, as the step stops there
        const first = m.firstobs.?;
        if (m.lrecl > 0) {
            const avail: u64 = (bytes.len - first) / m.lrecl;
            const rows: u64 = blk: {
                const c = m.nobs orelse break :blk 0; // not reached: lrecl > 0 gives a count
                // a count of 0 or less, or with a fraction: `_n_=nobs` is
                // never true and the step reads to the end of the file. Here
                // it reads to the end of its member: the source reads on
                // into the next member's records (D-038)
                if (c <= 0 or m.frac) break :blk ((m.data_end orelse bytes.len) - first) / m.lrecl;
                break :blk @min(@as(u64, @intCast(@min(c, std.math.maxInt(u63)))), avail);
            };
            var r: u64 = 0;
            while (r < rows) : (r += 1) {
                const rec = bytes[first + @as(usize, @intCast(r)) * m.lrecl ..][0..m.lrecl];
                const cells = try a.alloc(Value, m.vars.items.len);
                var col: usize = 0;
                for (m.vars.items, 0..) |v, i| {
                    const field = rec[col .. col + v.len];
                    // $ASCIIw. as $CHARw.: every byte is data; a character
                    // variable is blank padded, so trailing blanks go
                    cells[i] = if (v.is_char) .{ .str = try a.dupe(u8, std.mem.trimEnd(u8, field, " ")) } else xport.numberField(field);
                    col += v.len;
                }
                try ds.rows.append(a, cells);
            }
        }
        try out.append(a, ds);
        if (last and w.damaged != null) return .{ .members = out.items, .err = w.damaged };
    }
    if (w.damaged) |why| return .{ .members = out.items, .err = why };
    return .{ .members = out.items };
}

// ---- tests ----------------------------------------------------------------

const t = std.testing;

/// Re-frame a v5 `xport.write` as v8: rename the five section headers, put
/// the member name in the 32-byte field, and insert `labels` (a LABELV8 or
/// LABELV9 section, padded to 80) right before the OBS header.
fn asV8(a: std.mem.Allocator, v5: []const u8, labels: []const u8) ![]u8 {
    const out0 = try asV8Frame(a, v5, labels);
    // each NAMESTR: the long name at 88..120 and the three lengths at 120..126
    var h: usize = 0;
    while (std.mem.indexOfPos(u8, out0, h, "HEADER RECORD*******NAMSTV8")) |at| {
        const nv = std.fmt.parseInt(usize, std.mem.trim(u8, out0[at + 52 .. at + 58], " "), 10) catch 0;
        for (0..nv) |i| {
            const n = out0[at + 80 + i * 140 ..][0..140];
            @memcpy(n[88..96], n[8..16]);
            @memset(n[96..120], ' ');
            const ll = std.mem.trimEnd(u8, n[16..56], " ").len;
            const fl = std.mem.trimEnd(u8, n[56..64], " ").len;
            const il = std.mem.trimEnd(u8, n[72..80], " ").len;
            for ([_]usize{ ll, fl, il }, 0..) |v, k| {
                n[120 + 2 * k] = @intCast(v >> 8);
                n[121 + 2 * k] = @truncate(v);
            }
        }
        h = at + 80;
    }
    return out0;
}

fn asV8Frame(a: std.mem.Allocator, v5: []const u8, labels: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    var p: usize = 0;
    while (p + 80 <= v5.len) : (p += 80) {
        var rec: [80]u8 = undefined;
        @memcpy(&rec, v5[p .. p + 80]);
        if (std.mem.startsWith(u8, &rec, "HEADER RECORD*******")) {
            const pairs = [_][2][]const u8{ .{ "LIBRARY ", "LIBV8   " }, .{ "MEMBER  ", "MEMBV8  " }, .{ "DSCRPTR ", "DSCPTV8 " }, .{ "NAMESTR ", "NAMSTV8 " }, .{ "OBS     ", "OBSV8   " } };
            for (pairs) |pr| if (std.mem.eql(u8, rec[20..28], pr[0])) {
                @memcpy(rec[20..28], pr[1]);
                if (std.mem.eql(u8, pr[0], "OBS     ")) try out.appendSlice(a, labels);
            };
        }
        if (p >= 80 and std.mem.startsWith(u8, v5[p - 80 ..], "HEADER RECORD*******DSCRPTR")) {
            // the first descriptor record: the name in 32 bytes at 8..40
            var name: [32]u8 = [_]u8{' '} ** 32;
            @memcpy(name[0..8], v5[p + 8 .. p + 16]);
            var r2: [80]u8 = undefined;
            @memcpy(r2[0..8], rec[0..8]);
            @memcpy(r2[8..40], &name);
            @memcpy(r2[40..80], rec[16..56]);
            rec = r2;
        }
        try out.appendSlice(a, &rec);
    }
    try out.appendSlice(a, v5[p..]);
    return out.items;
}

fn textOnly(a: std.mem.Allocator, name: []const u8, pat: []const u8) !Dataset {
    var ds = Dataset.init(a, name);
    _ = try ds.addColumn("a", .char);
    _ = try ds.addColumn("b", .char);
    ds.setLen("a", 4);
    ds.setLen("b", 6);
    for (pat, 0..) |c, i| {
        const v = if (c == 'x') try std.fmt.allocPrint(a, "r{d}", .{i + 1}) else "";
        try ds.appendRow(&.{ .{ .str = v }, .{ .str = v } });
    }
    return ds;
}

fn rowNames(a: std.mem.Allocator, ds: *const Dataset) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (ds.rows.items) |r| try out.appendSlice(a, if (r[0].str.len == 0) "_," else try std.fmt.allocPrint(a, "{s},", .{r[0].str}));
    return out.items;
}

fn all(a: std.mem.Allocator, bytes: []const u8) !Result {
    return readLibrary(a, bytes, .{ .all = true });
}

fn one(a: std.mem.Allocator, bytes: []const u8) !*Dataset {
    const r = try all(a, bytes);
    if (r.err) |e| {
        std.debug.print("unexpected error: {s}\n", .{e});
        return error.TestUnexpectedResult;
    }
    if (r.members.len != 1) return error.TestUnexpectedResult;
    return r.members[0];
}

fn obsHeader(bytes: []u8) usize {
    return std.mem.indexOf(u8, bytes, "HEADER RECORD*******OBS").?;
}

fn namestr(bytes: []const u8, i: usize) usize {
    const h = std.mem.indexOf(u8, bytes, "HEADER RECORD*******NAMSTV8").? + 80;
    return h + i * 140;
}

test "%XPT2LOC (D-038): no count: the records over the record length, less the blank ones in the last 80-byte record" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // 10-byte records: 24 records in 240 bytes; records 17..24 lie in the
    // last 80-byte record and are blank, so they go; 3..16 stay
    var d1 = try textOnly(a, "txt", "xx" ++ "_" ** 22);
    const f1 = try xport.write(a, &d1);
    try t.expectEqualStrings("r1,r2," ++ "_," ** 14, try rowNames(a, try one(a, f1)));
    try t.expectEqualStrings("r1,r2," ++ "_," ** 14, try rowNames(a, try one(a, try asV8(a, f1, ""))));
    // a value in the last 80-byte record stops the drop there
    var d2 = try textOnly(a, "txt", "x" ++ "_" ** 17 ++ "x" ++ "_" ** 2);
    try t.expectEqual(@as(usize, 19), (try one(a, try xport.write(a, &d2))).rows.items.len);
    // a zero number is zero bytes, not blanks: its record is kept
    var z = Dataset.init(a, "zero");
    _ = try z.addColumn("n", .num);
    try z.appendRow(&.{.{ .num = 5 }});
    try z.appendRow(&.{.{ .num = 0 }});
    try t.expectEqual(@as(usize, 2), (try one(a, try xport.write(a, &z))).rows.items.len);
    // bytes after the last whole 80-byte record are not records of the walk,
    // and the generated step reads no partial record
    const tailed = try std.fmt.allocPrint(a, "{s}\n", .{try xport.write(a, &z)});
    try t.expectEqual(@as(usize, 2), (try one(a, tailed)).rows.items.len);
}

test "%XPT2LOC (D-038): a non-zero count is exact in a version 5 and a version 8 OBS header" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = try textOnly(a, "txt", "xxxx");
    const v5 = try a.dupe(u8, try xport.write(a, &d));
    const o = obsHeader(v5);
    // a count of 2 over 4 records: 2
    @memcpy(v5[o + 48 .. o + 63], "000000000000002");
    try t.expectEqualStrings("r1,r2,", try rowNames(a, try one(a, v5)));
    // a count of 3 with closing blank records: 3, blank ones included
    var d3 = try textOnly(a, "txt", "xx_");
    const f3 = try a.dupe(u8, try xport.write(a, &d3));
    const o3 = obsHeader(f3);
    @memcpy(f3[o3 + 48 .. o3 + 63], "              3");
    try t.expectEqualStrings("r1,r2,_,", try rowNames(a, try one(a, f3)));
    // the same in version 8
    const v8 = try asV8(a, try xport.write(a, &d), "");
    const o8 = obsHeader(v8);
    @memcpy(v8[o8 + 48 .. o8 + 80], "000000000000002" ++ "0" ** 17);
    try t.expectEqualStrings("r1,r2,", try rowNames(a, try one(a, v8)));
    // the count is 15 characters: what follows them is not read
    @memcpy(v8[o8 + 48 .. o8 + 80], "              3" ++ "9" ** 17);
    try t.expectEqualStrings("r1,r2,r3,", try rowNames(a, try one(a, v8)));
    // fifteen zeros are no count
    @memcpy(v8[o8 + 48 .. o8 + 80], "0" ** 32);
    try t.expectEqualStrings("r1,r2,r3,r4,", try rowNames(a, try one(a, v8)));
}

test "%XPT2LOC (D-038): a count over what the file holds reads the records there, and never overflows" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = try textOnly(a, "txt", "xx");
    const v8 = try asV8(a, try xport.write(a, &d), "");
    const o = obsHeader(v8);
    // the step stops at the end of the file: the 8 records of its one
    // 80-byte block. A count of 0 or less or with a fraction is never `_n_`,
    // so the step reads to the end too
    for ([_][]const u8{ "1152921504606846977", "4611686018427387905", "9223372036854775808", "999999999999999", "-5", "              0", "1.5" }) |c| {
        @memset(v8[o + 48 .. o + 80], ' ');
        @memcpy(v8[o + 48 ..][0..c.len], c);
        try t.expectEqual(@as(usize, 8), (try one(a, v8)).rows.items.len);
    }
    // with a member after it, a count of 0 reads to the end of its own
    // member (the source reads on into the next one: D-038); a count over
    // its records reads on into the next member, as the source does
    var two = try textOnly(a, "two", "x");
    const f2 = try asV8(a, try xport.write(a, &two), "");
    const lib = try std.fmt.allocPrint(a, "{s}{s}", .{ v8, f2[240..] });
    const ol = obsHeader(lib);
    @memcpy(lib[ol + 48 .. ol + 63], "              0");
    const r0 = try all(a, lib);
    try t.expectEqual(@as(usize, 2), r0.members.len);
    try t.expectEqual(@as(usize, 8), r0.members[0].rows.items.len);
    @memcpy(lib[ol + 48 .. ol + 63], "             10");
    try t.expectEqual(@as(usize, 10), (try all(a, lib)).members[0].rows.items.len);
}

test "%XPT2LOC (D-038): formats: the NAMESTR's with a $ for text, LABELV9's text whole" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = Dataset.init(a, "fmt");
    _ = try d.addColumn("c", .char);
    _ = try d.addColumn("n", .num);
    d.setLen("c", 4);
    d.setFormat("c", "CHAR4.");
    d.setInformat("c", "$UPCASE4.");
    d.setFormat("n", "DATE9.");
    try d.appendRow(&.{ .{ .str = "ab" }, .{ .num = 1 } });
    const v5 = try xport.write(a, &d);
    const ds = try one(a, v5);
    try t.expectEqualStrings("$CHAR4.", ds.columns.items[0].format.?);
    try t.expectEqualStrings("$UPCASE4.", ds.columns.items[0].informat.?);
    try t.expectEqualStrings("DATE9.", ds.columns.items[1].format.?);

    // LABELV9 for variable 2 (n): format and informat texts as written, and
    // the NAMESTR's format name is skipped as its length is over 8
    const fmt = "E8601DTFMT20.3";
    const ifmt = "ANYDTDTM_X12.";
    var sec: std.ArrayList(u8) = .empty;
    try sec.appendSlice(a, "HEADER RECORD*******LABELV9 HEADER RECORD!!!!!!!1" ++ " " ** 31);
    for ([_]u16{ 2, 1, 0, fmt.len, ifmt.len }) |v| try sec.appendSlice(a, &.{ @intCast(v >> 8), @truncate(v) });
    try sec.appendSlice(a, "n" ++ fmt ++ ifmt);
    while (sec.items.len % 80 != 0) try sec.append(a, ' ');
    const v8 = try asV8(a, v5, sec.items);
    const ns = namestr(v8, 1);
    v8[ns + 122] = 0;
    v8[ns + 123] = 10; // fmtname_len 10: the NAMESTR's format is not written
    v8[ns + 124] = 0;
    v8[ns + 125] = 10;
    const d8 = try one(a, v8);
    try t.expectEqualStrings(fmt, d8.columns.items[1].format.?);
    try t.expectEqualStrings(ifmt, d8.columns.items[1].informat.?);
    // a LABELV9 entry for a name no variable has labels nothing
    @memcpy(v8[std.mem.indexOf(u8, v8, "LABELV9").? + 60 + 10 ..][0..1], "q");
    const dq = try one(a, v8);
    try t.expect(dq.columns.items[1].format == null);
}

test "%XPT2LOC (D-038): labels: the NAMESTR's when 0 < length <= 40; LABELV8 by name" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = Dataset.init(a, "lab");
    _ = try d.addColumn("x", .num);
    _ = try d.addColumn("y", .num);
    d.setLabel("x", "label x");
    d.setLabel("y", "label y");
    try d.appendRow(&.{ .{ .num = 1 }, .{ .num = 2 } });
    const v8 = try asV8(a, try xport.write(a, &d), "");
    // x: label length 0 in the v8 field: no label; y: 41: no label either
    v8[namestr(v8, 0) + 121] = 0;
    v8[namestr(v8, 1) + 121] = 41;
    const ds = try one(a, v8);
    try t.expect(ds.columns.items[0].label == null);
    try t.expect(ds.columns.items[1].label == null);
    // a LABELV8 entry whose number says 1 but whose name is y labels y
    var sec: std.ArrayList(u8) = .empty;
    try sec.appendSlice(a, "HEADER RECORD*******LABELV8 HEADER RECORD!!!!!!!1" ++ " " ** 31);
    for ([_]u16{ 1, 1, 3 }) |v| try sec.appendSlice(a, &.{ @intCast(v >> 8), @truncate(v) });
    try sec.appendSlice(a, "yLBL");
    while (sec.items.len % 80 != 0) try sec.append(a, ' ');
    const w = try asV8(a, try xport.write(a, &d), sec.items);
    const dw = try one(a, w);
    try t.expectEqualStrings("label x", dw.columns.items[0].label.?);
    try t.expectEqualStrings("LBL", dw.columns.items[1].label.?);
}

test "%XPT2LOC (D-038): $ASCIIw. keeps NUL bytes; a numeric of length 2 is 3, of length 1 an error" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = Dataset.init(a, "nul");
    _ = try d.addColumn("c", .char);
    d.setLen("c", 4);
    try d.appendRow(&.{.{ .str = "ab" }});
    const f = try a.dupe(u8, try xport.write(a, &d));
    const o = obsHeader(f) + 80;
    @memcpy(f[o .. o + 4], "ab\x00\x00");
    try t.expectEqualStrings("ab\x00\x00", (try one(a, f)).rows.items[0][0].str);

    var n = Dataset.init(a, "short");
    _ = try n.addColumn("n", .num);
    try n.appendRow(&.{.{ .num = 1 }});
    const g = try a.dupe(u8, try xport.write(a, &n));
    const ns = std.mem.indexOf(u8, g, "HEADER RECORD*******NAMESTR").? + 80;
    g[ns + 5] = 2;
    const ds = try one(a, g);
    try t.expectEqual(@as(?usize, 3), ds.columns.items[0].len);
    try t.expectEqual(@as(f64, 1), ds.rows.items[0][0].num);
    g[ns + 5] = 1;
    const r = try all(a, g);
    try t.expect(r.err != null);
    try t.expectEqual(@as(usize, 0), r.members.len);
}

test "%XPT2LOC (D-038): a member or variable name SAS cannot use is an error; a member named N is read" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = try textOnly(a, "n", "x");
    const f = try a.dupe(u8, try xport.write(a, &d));
    // member N: wanted by MEMLIST=N
    const w = try parseMemlist(a, "N");
    const r = try readLibrary(a, f, w);
    try t.expectEqual(@as(usize, 1), r.members.len);
    // a blank member name
    const desc = std.mem.indexOf(u8, f, "HEADER RECORD*******DSCRPTR").? + 80;
    @memset(f[desc + 8 .. desc + 16], ' ');
    try t.expect((try all(a, f)).err != null);
    // a variable name with a blank inside
    const g = try a.dupe(u8, try xport.write(a, &d));
    const ns = std.mem.indexOf(u8, g, "HEADER RECORD*******NAMESTR").? + 80;
    @memcpy(g[ns + 8 .. ns + 16], "a b     ");
    try t.expect((try all(a, g)).err != null);
}

test "%XPT2LOC (D-038): MEMLIST= read as %make_memwant_fmt reads it" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const w1 = try parseMemlist(a, "dm 'it''s'n \"ae\"");
    try t.expect(!w1.all);
    try t.expectEqual(@as(usize, 3), w1.names.len);
    try t.expectEqualStrings("DM", w1.names[0]);
    try t.expectEqualStrings("IT'S", w1.names[1]);
    try t.expectEqualStrings("AE", w1.names[2]);
    // a name over 32 characters is cut to 32, as the format's $32 start
    const w2 = try parseMemlist(a, "a" ** 40);
    try t.expectEqualStrings("A" ** 32, w2.names[0]);
    try t.expect(w2.wants("a" ** 32));
    try t.expect((try parseMemlist(a, "_all_")).all);
    try t.expect((try parseMemlist(a, "dm _ALL_")).all);
    // an empty list wants only a blank name: no member of a valid file
    const we = try parseMemlist(a, "");
    try t.expect(!we.all and we.wants("") and !we.wants("DM"));
    // only the space separates names; a tab is part of a name
    try t.expectEqual(@as(usize, 1), (try parseMemlist(a, "dm\tae")).names.len);
    try t.expectEqual(@as(usize, 2), (try parseMemlist(a, "dm ae")).names.len);
    // an odd run of double quotes inside a name is the macro's syntax error;
    // an even run is a doubled quote in the string: one `"` in the name
    try t.expect((try parseMemlist(a, "'a\"b'")).odd_quote);
    try t.expect((try parseMemlist(a, "\"a\"\"b\"")).odd_quote);
    try t.expect((try parseMemlist(a, "'a\"\"\"b'")).odd_quote);
    try t.expect((try parseMemlist(a, "'a\"\"\"\"b' 'c\"'")).odd_quote);
    try t.expect(!(try parseMemlist(a, "'it''s'")).odd_quote);
    const wq = try parseMemlist(a, "'a\"\"b' 'c\"\"\"\"d'");
    try t.expect(!wq.odd_quote);
    try t.expectEqualStrings("A\"B", wq.names[0]);
    try t.expectEqualStrings("C\"\"D", wq.names[1]);
    // the $32 cut is on the string's value, after the doubled quote is one
    const wc = try parseMemlist(a, "'" ++ "b" ** 30 ++ "\"\"x'");
    try t.expectEqualStrings("B" ** 30 ++ "\"X", wc.names[0]);
}

test "%XPT2LOC (D-038): a header is matched on its 48 bytes" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var one_ = try textOnly(a, "first", "xx");
    var two = Dataset.init(a, "second");
    _ = try two.addColumn("n", .num);
    try two.appendRow(&.{.{ .num = 7 }});
    const f1 = try xport.write(a, &one_);
    const f2 = try xport.write(a, &two);
    const lib = try std.fmt.allocPrint(a, "{s}{s}", .{ f1, f2[240..] });
    const r = try all(a, lib);
    try t.expectEqual(@as(usize, 2), r.members.len);
    try t.expectEqualStrings("first", r.members[0].name);
    try t.expectEqualStrings("second", r.members[1].name);
    try t.expectEqual(@as(f64, 7), r.members[1].rows.items[0][0].num);
    // the second MEMBER and DSCRPTR headers spoiled after byte 28: they are
    // records, not headers, so no second member starts there, and the
    // second NAMESTR and OBS headers fall to the first member, whose
    // generated step then fails
    const m2 = std.mem.lastIndexOf(u8, lib, "HEADER RECORD*******MEMBER").?;
    const bad = try a.dupe(u8, lib);
    bad[m2 + 30] = 'x';
    bad[m2 + 80 + 30] = 'x';
    const rb = try all(a, bad);
    try t.expectEqual(@as(usize, 0), rb.members.len);
    try t.expect(rb.err != null);
    // spoiled in its first 20 bytes, it is no header either way
    const bad2 = try a.dupe(u8, lib);
    bad2[m2 + 3] = 'x';
    bad2[m2 + 80 + 3] = 'x';
    try t.expectEqual(@as(usize, 0), (try all(a, bad2)).members.len);
    // MEMLIST= picks the second member only
    const r2 = try readLibrary(a, lib, try parseMemlist(a, "second"));
    try t.expectEqual(@as(usize, 1), r2.members.len);
    try t.expectEqualStrings("second", r2.members[0].name);
    // not a transport file: no member and no error
    const rn = try all(a, "not a transport file");
    try t.expectEqual(@as(usize, 0), rn.members.len);
    try t.expect(rn.err == null);
}

test "%XPT2LOC (D-038): a type other than 1 or 2 and two variables of one name are errors" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = Dataset.init(a, "ty");
    _ = try d.addColumn("x", .num);
    _ = try d.addColumn("y", .num);
    try d.appendRow(&.{ .{ .num = 1 }, .{ .num = 2 } });
    const f = try a.dupe(u8, try xport.write(a, &d));
    try t.expect((try all(a, f)).err == null);
    const ns = std.mem.indexOf(u8, f, "HEADER RECORD*******NAMESTR").? + 80;
    const g = try a.dupe(u8, f);
    g[ns + 1] = 3; // x's type 3
    const r = try all(a, g);
    try t.expectEqual(@as(usize, 0), r.members.len);
    try t.expect(std.mem.indexOf(u8, r.err.?, "type") != null);
    const h = try a.dupe(u8, f);
    @memcpy(h[ns + 140 + 8 .. ns + 140 + 16], "X       "); // y named X
    const r2 = try all(a, h);
    try t.expectEqual(@as(usize, 0), r2.members.len);
    try t.expectEqualStrings("two variables have one name", r2.err.?);
}

test "%XPT2LOC (D-038): LABELV8/LABELV9 texts as the macro's variables hold them" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = Dataset.init(a, "lv");
    _ = try d.addColumn("x", .num);
    try d.appendRow(&.{.{ .num = 1 }});
    const v5 = try xport.write(a, &d);
    // a label of 300 (label $256 keeps 256) and a format of 60 ($50 keeps 50)
    const label = "L" ** 300;
    const fmt = "F" ** 60;
    var sec: std.ArrayList(u8) = .empty;
    try sec.appendSlice(a, "HEADER RECORD*******LABELV9 HEADER RECORD!!!!!!!1" ++ " " ** 31);
    for ([_]u16{ 1, 1, label.len, fmt.len, 0 }) |v| try sec.appendSlice(a, &.{ @intCast(v >> 8), @truncate(v) });
    try sec.appendSlice(a, "x" ++ label ++ fmt);
    while (sec.items.len % 80 != 0) try sec.append(a, ' ');
    const ds = try one(a, try asV8(a, v5, sec.items));
    try t.expectEqualStrings("L" ** 256, ds.columns.items[0].label.?);
    try t.expectEqualStrings("F" ** 50, ds.columns.items[0].format.?);
    // the entry's bytes past 512 are lost (buffer $512): a label of 600
    // leaves 511 bytes after the name, so the format after it is empty
    const long = "M" ** 600;
    var s2: std.ArrayList(u8) = .empty;
    try s2.appendSlice(a, "HEADER RECORD*******LABELV9 HEADER RECORD!!!!!!!1" ++ " " ** 31);
    for ([_]u16{ 1, 1, long.len, 6, 0 }) |v| try s2.appendSlice(a, &.{ @intCast(v >> 8), @truncate(v) });
    try s2.appendSlice(a, "x" ++ long ++ "DATE9.");
    while (s2.items.len % 80 != 0) try s2.append(a, ' ');
    const d2 = try one(a, try asV8(a, v5, s2.items));
    try t.expectEqualStrings("M" ** 256, d2.columns.items[0].label.?);
    try t.expect(d2.columns.items[0].format == null);
}

test "%XPT2LOC (D-038): the LABELV cuts at their edges: buffer 512, name 32, informat 50" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = Dataset.init(a, "edge");
    _ = try d.addColumn("x", .num);
    try d.appendRow(&.{.{ .num = 1 }});
    const v5 = try xport.write(a, &d);
    // one LABELV9 entry: name x, a label of `ll` bytes, then `fmt`, `inf`
    const entry = struct {
        fn make(al: std.mem.Allocator, name: []const u8, ll: usize, fmt: []const u8, inf: []const u8) ![]const u8 {
            var sec: std.ArrayList(u8) = .empty;
            try sec.appendSlice(al, "HEADER RECORD*******LABELV9 HEADER RECORD!!!!!!!1" ++ " " ** 31);
            for ([_]usize{ 1, name.len, ll, fmt.len, inf.len }) |v| try sec.appendSlice(al, &.{ @intCast(v >> 8), @truncate(v) });
            try sec.appendSlice(al, name);
            for (0..ll) |_| try sec.append(al, 'L');
            try sec.appendSlice(al, fmt);
            try sec.appendSlice(al, inf);
            while (sec.items.len % 80 != 0) try sec.append(al, ' ');
            return sec.items;
        }
    };
    // a format that ends at byte 512 is whole; one that ends at 513 loses its last byte
    const at512 = try one(a, try asV8(a, v5, try entry.make(a, "x", 505, "DATE9.", "")));
    try t.expectEqualStrings("DATE9.", at512.columns.items[0].format.?);
    const at513 = try one(a, try asV8(a, v5, try entry.make(a, "x", 506, "DATE9.", "")));
    try t.expectEqualStrings("DATE9", at513.columns.items[0].format.?);
    // an informat of 50 is kept whole, one of 51 is cut to 50
    const inf50 = try one(a, try asV8(a, v5, try entry.make(a, "x", 1, "", "I" ** 50)));
    try t.expectEqualStrings("I" ** 50, inf50.columns.items[0].informat.?);
    const inf51 = try one(a, try asV8(a, v5, try entry.make(a, "x", 1, "", "J" ** 51)));
    try t.expectEqualStrings("J" ** 50, inf51.columns.items[0].informat.?);
    // a variable named with 32 characters: an entry name of 33 is cut to 32
    // and matches it; one of 31 does not
    const long = "v" ** 32;
    const w33 = try asV8(a, v5, try entry.make(a, long ++ "z", 3, "", ""));
    @memcpy(w33[namestr(w33, 0) + 88 ..][0..32], long);
    try t.expectEqualStrings("LLL", (try one(a, w33)).columns.items[0].label.?);
    const w31 = try asV8(a, v5, try entry.make(a, "v" ** 31, 3, "", ""));
    @memcpy(w31[namestr(w31, 0) + 88 ..][0..32], long);
    try t.expect((try one(a, w31)).columns.items[0].label == null);
}
