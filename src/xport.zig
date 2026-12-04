//! XPORT v5/v8 (`.xpt`) reader — the openly-documented SAS Transport file format
//! (TS-140). A stream of 80-byte header records framing byte-packed descriptor
//! and observation data:
//!
//!   LIBRARY header  (80) + 2 real header records (160)
//!   MEMBER  header  (80)  — NAMESTR size (140) at offset 74
//!   DSCRPTR header  (80)
//!   member descriptor     (2 records, 160)
//!   NAMESTR header  (80)  — variable count at offset 54
//!   NAMESTR records       (nvars × 140 bytes, contiguous, padded to 80)
//!   OBS     header  (80)
//!   observations          (obs_len bytes each, to the next member header
//!                          or EOF, padded to 80)
//!
//! …and that MEMBER…OBS block may REPEAT — a transport file is a library.
//!
//! A NAMESTR gives each variable's type (1=numeric, 2=char), length, 8-char
//! name, 40-char label, and format/informat (8-char name + width + decimals):
//!   ntype 0 | nlng 4 | nname 8 | nlabel 16 | nform 56, nfl 64, nfd 66 |
//!   niform 72, nifl 80, nifd 82 | npos 84   (TS-140 v5 layout)
//! Char values are ASCII, blank-padded; numeric values are 8-byte IBM
//! System/360 hex floating point. The first member is read (the SDTM `.xpt`
//! files here are one member each).
//!
//! Version 8 ("The SAS XPORT Version 8 format", the TS-140 v8 notes) has the
//! same frame with v8 header names (LIBV8, MEMBV8, DSCPTV8, NAMSTV8, OBSV8), a
//! 32-char member name in the first descriptor record, the full variable name
//! at NAMESTR 88..120 (label length at 120..122), an optional LABELV8/LABELV9
//! section after the NAMESTRs for labels over 40 and names/formats over 8, and
//! the observation count in the OBSV8 header. `read` (the XPORT engine) takes
//! v5 only and refuses v8; `readLibrary` (%XPT2LOC) takes both (D-038); `write`
//! emits v5.

const std = @import("std");
const Dataset = @import("dataset.zig").Dataset;
const Value = @import("value.zig").Value;
const format = @import("format.zig");
const diag = @import("diag.zig");

const Var = struct {
    name: []const u8,
    is_char: bool,
    len: usize,
    label: []const u8, // trimmed, may be empty
    form: []const u8,
    nfl: u16,
    nfd: u16, // format name / width / decimals
    iform: []const u8,
    nifl: u16,
    nifd: u16, // informat name / width / decimals
};

/// ponytail: NotXport doubles as the writer's loud-refusal tag (a specific
/// ERROR is reported first) — main's write path switches on exactly these two.
pub const Error = error{ NotXport, OutOfMemory };

/// `read` refuses a version 8 file: the XPORT engine reads version 5 only
/// (D-038). %XPT2LOC reads both, through `readLibrary`.
pub const ReadError = Error || error{Version8};

/// Whether `bytes` start with the version 8 LIBRARY header (`LIBV8`).
pub fn isV8(bytes: []const u8) bool {
    return std.mem.startsWith(u8, bytes, "HEADER RECORD*******LIBV8   HEADER");
}

/// How a member's observations are counted: as the XPORT engine reads a
/// version 5 member (D-037), or as SAS's %XPT2LOC macro does (D-038).
const Mode = enum { engine, xpt2loc };

/// The XPORT engine: parse a version 5 file into a Dataset named `name` (its
/// first member). A version 8 file is error.Version8 (D-038): TS-140 v8, "the
/// header records for Version 8-style transport files are all different from
/// their Version 6 counterparts in order to ensure that the files are rejected
/// by the XPORT engine and recognized differently by the %XPT2LOC macro".
pub fn read(a: std.mem.Allocator, bytes: []const u8, name: []const u8) ReadError!*Dataset {
    if (isV8(bytes)) return error.Version8;
    if (bytes.len < 640) return error.NotXport;
    if (!std.mem.startsWith(u8, bytes, "HEADER RECORD*******LIBRARY HEADER")) return error.NotXport;
    return (try readMember(a, bytes, 240, false, .engine, name)).ds;
}

/// %XPT2LOC (D-038): every member of a version 5 or version 8 transport file,
/// each named by the member name its descriptor holds, in file order. Not a
/// transport file at all: an empty list (SAS's macro finds no header and
/// writes nothing). A damaged member: NotXport.
pub fn readLibrary(a: std.mem.Allocator, bytes: []const u8) Error![]*Dataset {
    var out: std.ArrayList(*Dataset) = .empty;
    const v8 = isV8(bytes);
    if (!v8 and !std.mem.startsWith(u8, bytes, "HEADER RECORD*******LIBRARY HEADER")) return out.items;
    if (bytes.len < 640) return error.NotXport;
    var p: usize = 240;
    while (p < bytes.len) {
        if (!header(bytes, p, if (v8) "MEMBV8  " else "MEMBER  ")) return error.NotXport;
        const m = try readMember(a, bytes, p, v8, .xpt2loc, null);
        try out.append(a, m.ds);
        p = m.end;
    }
    return out.items;
}

const Member = struct { ds: *Dataset, end: usize };

/// One member from its MEMBER header at `start`. `name` null: the member name
/// its first descriptor record holds (8 bytes in version 5, 32 in version 8).
/// `end` is where the member's observations end: the next member's header or
/// the end of the file.
fn readMember(a: std.mem.Allocator, bytes: []const u8, start: usize, v8: bool, mode: Mode, name: ?[]const u8) Error!Member {
    var p = start;
    if (!header(bytes, p, if (v8) "MEMBV8  " else "MEMBER  ")) return error.NotXport;
    const namestr_size = parseNum(bytes[p + 74 .. p + 78]) orelse 140;
    // data set label: bytes 32..72 of the second descriptor record (same in v8;
    // v8 widens only the member NAME, in the first record)
    const ds_label = if (bytes.len >= p + 240 + 72) trimTrail(bytes[p + 240 + 32 .. p + 240 + 72]) else "";
    if (!header(bytes, p + 80, if (v8) "DSCPTV8 " else "DSCRPTR ")) return error.NotXport;
    if (p + 160 + 40 > bytes.len) return error.NotXport;
    const stamp = trimTrail(bytes[p + 160 + 8 .. p + 160 + @as(usize, if (v8) 40 else 16)]);
    p += 80 + 80 + 160; // MEMBER header, DSCRPTR header, 2 descriptor records
    if (!header(bytes, p, if (v8) "NAMSTV8 " else "NAMESTR ")) return error.NotXport;
    const nvars = parseNum(bytes[p + 54 .. p + 58]) orelse return error.NotXport;
    p += 80;

    // NAMESTR records — a contiguous stream of `nvars` × `namestr_size` bytes.
    const vars = try a.alloc(Var, nvars);
    var obs_len: usize = 0;
    for (0..nvars) |i| {
        const off = p + i * namestr_size;
        if (off + 16 > bytes.len) return error.NotXport;
        if (off + @max(namestr_size, 88) > bytes.len or namestr_size < 88) return error.NotXport;
        const ns = bytes[off..];
        vars[i] = .{
            .name = trimTrail(ns[8..16]),
            .is_char = be16(ns[0..2]) == 2,
            .len = be16(ns[4..6]),
            .label = trimTrail(ns[16..56]),
            .form = trimTrail(ns[56..64]),
            .nfl = be16(ns[64..66]),
            .nfd = be16(ns[66..68]),
            .iform = trimTrail(ns[72..80]),
            .nifl = be16(ns[80..82]),
            .nifd = be16(ns[82..84]),
        };
        // v8 NAMESTR: the full name (up to 32) at 88..120. A label over 40 and
        // format names over 8 come only from the LABELV8/LABELV9 section below.
        if (v8 and namestr_size >= 120) {
            const long = trimTrail(ns[88..120]);
            if (long.len > 0) vars[i].name = long;
        }
        // A numeric is 2..8 bytes (SAS LENGTH 3..8; a short one keeps the
        // high-order bytes of the IBM float). 0 or over 8 is a damaged NAMESTR.
        if (!vars[i].is_char and (vars[i].len == 0 or vars[i].len > 8)) return error.NotXport;
        obs_len += vars[i].len;
    }
    p = roundUp(p + nvars * namestr_size, 80); // NAMESTR section padded to 80

    // v8 only: an optional LABELV8 (name + label) or LABELV9 (name + label +
    // format + informat) section, present when some name is over 8, a label
    // over 40, or a format name over 8. Header bytes 48.. hold the record count;
    // each record is 2-byte big-endian fields (1-based variable number, then the
    // lengths) followed by the texts, records packed back to back, the section
    // padded to 80.
    if (v8 and p + 80 <= bytes.len and (header(bytes, p, "LABELV8 ") or header(bytes, p, "LABELV9 "))) {
        const v9 = header(bytes, p, "LABELV9 ");
        const count = parseNum(bytes[p + 48 .. p + 80]) orelse return error.NotXport;
        var q = p + 80;
        const nfields: usize = if (v9) 5 else 3;
        for (0..count) |_| {
            if (q + 2 * nfields > bytes.len) return error.NotXport;
            const varnum = be16(bytes[q..][0..2]);
            const name_len = be16(bytes[q + 2 ..][0..2]);
            const label_len = be16(bytes[q + 4 ..][0..2]);
            const fmt_len: usize = if (v9) be16(bytes[q + 6 ..][0..2]) else 0;
            const ifmt_len: usize = if (v9) be16(bytes[q + 8 ..][0..2]) else 0;
            q += 2 * nfields;
            if (q + name_len + label_len + fmt_len + ifmt_len > bytes.len) return error.NotXport;
            if (varnum == 0 or varnum > nvars) return error.NotXport;
            const v = &vars[varnum - 1];
            const nm = trimTrail(bytes[q .. q + name_len]);
            q += name_len;
            const lb = trimTrail(bytes[q .. q + label_len]);
            q += label_len;
            if (nm.len > 0) v.name = nm;
            v.label = lb;
            if (v9) {
                const fm = trimTrail(bytes[q .. q + fmt_len]);
                q += fmt_len;
                const im = trimTrail(bytes[q .. q + ifmt_len]);
                q += ifmt_len;
                if (fm.len > 0) v.form = fm;
                if (im.len > 0) v.iform = im;
            }
        }
        p = roundUp(q, 80);
    }
    if (!header(bytes, p, if (v8) "OBSV8   " else "OBS     ")) return error.NotXport;
    // v8 may state the observation count in the OBS header (bytes 48..80); v5
    // does not. A writer may also leave that field blank or all zeros, so only
    // a positive count is trusted. That count is exact, which also settles the
    // all-blank-observation ambiguity. Zero or absent falls back to the v5 scan,
    // which still finds a genuinely empty member empty, and never drops rows.
    const nobs: ?usize = if (v8) blk: {
        const n = parseNum(bytes[p + 48 .. p + 80]) orelse break :blk null;
        break :blk if (n > 0) n else null;
    } else null;
    p += 80; // OBS header

    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, name orelse try a.dupe(u8, stamp));
    if (ds_label.len > 0) ds.label = try a.dupe(u8, ds_label);
    for (vars) |v| {
        _ = try ds.addColumn(v.name, if (v.is_char) .char else .num);
        // restore the metadata the NAMESTR carries (BUG-xportmeta)
        if (v.is_char) ds.setLen(v.name, v.len); // declared char width
        if (v.label.len > 0) ds.setLabel(v.name, try a.dupe(u8, v.label));
        if (try fmtSpec(a, v.form, v.nfl, v.nfd)) |f| ds.setFormat(v.name, f);
        if (try fmtSpec(a, v.iform, v.nifl, v.nifd)) |f| ds.setInformat(v.name, f);
    }
    // F7(b): the observation section ends at the NEXT member's header. The V5
    // format is a LIBRARY — repeated MEMBER sections are legal — and sections
    // are 80-aligned, so a following member starts with a "HEADER RECORD***…"
    // signature on an 80-byte boundary. Without this bound the walk decoded
    // member 2's headers as garbage observations appended to member 1. The
    // engine serves the first member (one member per libref file — the same
    // line as the writer); %XPT2LOC reads every member.
    var obs_end = bytes.len;
    var b = p;
    while (b + 20 <= bytes.len) : (b += 80) {
        if (std.mem.startsWith(u8, bytes[b..], "HEADER RECORD*******")) {
            obs_end = b;
            break;
        }
    }
    if (obs_len == 0) return .{ .ds = ds, .end = obs_end };
    if (mode == .xpt2loc) {
        try readObsXpt2loc(a, ds, vars, bytes[p..obs_end], obs_len, nobs);
        return .{ .ds = ds, .end = obs_end };
    }
    // Observations to the member boundary; the final all-blank record is
    // 80-boundary padding. A stated v8 count reads exactly that many.
    var o = p;
    var broke_blank = false;
    var nread: usize = 0;
    while (o + obs_len <= obs_end) : (o += obs_len) {
        if (nobs) |n| if (nread == n) break;
        const rec = bytes[o .. o + obs_len];
        if (nobs == null and allBlank(rec)) {
            broke_blank = true;
            break;
        }
        try ds.rows.append(a, try decodeRecord(a, vars, rec));
        nread += 1;
    }
    // A stated count the bytes cannot hold is a truncated file. (A count that
    // overstates by less than the final padding is undetectable: the padding
    // decodes as rows.)
    if (nobs) |n| {
        if (nread != n) return error.NotXport;
        return .{ .ds = ds, .end = obs_end };
    }
    // D-037: the one change to this reader. A member whose columns are all
    // text, with no stated count, which holds a record with a value after
    // the all-blank record the scan stopped at: the blank records before its
    // last record with a value are data, so every record up to that one is
    // read. A writer pads the section to whole 80-byte blocks: bytes after
    // the last block may only be blanks, NULs, CRs and LFs (a record ending
    // there ends in them), and the section may hold no header of a
    // later member: otherwise the member reads as before. A record holding
    // only blanks, NULs, CRs and LFs is no value. Every other file reads
    // exactly as before.
    if (broke_blank and nobs == null) extend: {
        for (vars) |v| if (!v.is_char) break :extend;
        const blocks_end = p + (obs_end - p) / 80 * 80;
        if (hasValue(bytes[blocks_end..obs_end])) break :extend;
        if (std.mem.indexOf(u8, bytes[p..obs_end], "HEADER RECORD*******") != null) break :extend;
        var last: ?usize = null;
        var r = o;
        while (r + obs_len <= obs_end) : (r += obs_len) {
            if (hasValue(bytes[r .. r + obs_len])) last = r;
        }
        const l = last orelse break :extend;
        while (o <= l) : (o += obs_len) try ds.rows.append(a, try decodeRecord(a, vars, bytes[o .. o + obs_len]));
    }
    // GAP-xportio-low F13: a non-blank tail after the last full observation
    // is a TRUNCATED/damaged file — v5 carries no observation count, so a cut
    // landing exactly on a record boundary is format-undetectable, but a
    // partial trailing record is real damage. Fail LOUD (the libname load
    // path renders NotXport as "damaged or truncated", NOTE-truncreadmsg)
    // instead of silently returning the surviving rows. Basis: HOUSE RULE —
    // TS-140 is silent on truncation. The all-blank break stays unchecked:
    // an all-zero-numeric observation is all-zero bytes, genuinely ambiguous
    // with padding in v5 (ponytail ceiling, pre-existing).
    if (!broke_blank and o < obs_end and !allBlank(bytes[o..obs_end]))
        return error.NotXport;
    return .{ .ds = ds, .end = obs_end };
}

/// %XPT2LOC's count of a member's observations (D-038), from SAS's published
/// source of the macro (Usage Note 46944): a positive OBS/OBSV8 count is
/// exact. Without one the member holds floor(section / record length)
/// records, and when a record is under 80 bytes the all-blank records inside
/// the last 80-byte record are dropped, from the end back to the first with a
/// value ("a legitimate observation with all blanks will be discarded"). The
/// section is its whole 80-byte records; bytes after them are not read.
fn readObsXpt2loc(a: std.mem.Allocator, ds: *Dataset, vars: []const Var, sect_in: []const u8, obs_len: usize, nobs: ?usize) Error!void {
    const sect = sect_in[0 .. sect_in.len / 80 * 80];
    const n: usize = if (nobs) |c| blk: {
        if (c * obs_len > sect.len) return error.NotXport; // a count the bytes cannot hold
        break :blk c;
    } else blk: {
        var k = sect.len / obs_len;
        if (obs_len < 80 and sect.len >= 80) {
            const lastrec = sect[sect.len - 80 ..];
            var j = (k * obs_len) % 80;
            if (j == 0) j = 80;
            // SAS: do j = j + 1 - lrecl to 1 by -lrecl (1-based starts)
            while (j >= obs_len) : (j -= obs_len) {
                // SAS compares the text with ' ': only blanks are blank, a
                // zero byte (an all-zero number) is not
                const rec = lastrec[j - obs_len .. j];
                if (std.mem.indexOfNone(u8, rec, " ") != null) break;
                k -= 1;
            }
        }
        break :blk k;
    };
    for (0..n) |r| {
        const rec = sect[r * obs_len ..][0..obs_len];
        const cells = try a.alloc(Value, vars.len);
        var col: usize = 0;
        for (vars, 0..) |v, i| {
            const field = rec[col .. col + v.len];
            cells[i] = if (v.is_char) .{ .str = try a.dupe(u8, trimTrail(field)) } else blk: {
                var f8 = [_]u8{0} ** 8;
                @memcpy(f8[0..field.len], field);
                break :blk ibmToValue(&f8);
            };
            col += v.len;
        }
        try ds.rows.append(a, cells);
    }
}

/// One observation's cells from its record.
fn decodeRecord(a: std.mem.Allocator, vars: []const Var, rec: []const u8) Error![]Value {
    const cells = try a.alloc(Value, vars.len);
    var col: usize = 0;
    for (vars, 0..) |v, i| {
        const field = rec[col .. col + v.len];
        cells[i] = if (v.is_char) .{ .str = try a.dupe(u8, trimTrail(field)) } else blk: {
            // short numerics drop low-order mantissa bytes: zero-fill to 8
            var f8 = [_]u8{0} ** 8;
            @memcpy(f8[0..field.len], field);
            break :blk ibmToValue(&f8);
        };
        col += v.len;
    }
    return cells;
}

/// D-037: whether a record holds a value: a byte other than a blank, a NUL
/// (allBlank's padding), a CR or a LF (line ends a text-mode transfer adds).
fn hasValue(rec: []const u8) bool {
    for (rec) |c| if (c != ' ' and c != 0 and c != '\r' and c != '\n') return true;
    return false;
}

/// Whether the 80-byte record at `p` is the section header `kind` (8 chars,
/// blank padded, e.g. "MEMBER  ", "NAMSTV8 ").
/// The whole 80-byte record must be present: callers read fields up to byte 80
/// of it (the OBSV8 and LABELV8 counts at 48..80), and a file cut inside its
/// last header is truncated, so NotXport, never a read past the buffer.
fn header(bytes: []const u8, p: usize, kind: []const u8) bool {
    if (p + 80 > bytes.len) return false;
    return std.mem.startsWith(u8, bytes[p..], "HEADER RECORD*******") and std.mem.eql(u8, bytes[p + 20 .. p + 28], kind);
}

/// Serialize a Dataset to XPORT v5 bytes — the inverse of `read`, byte-compatible
/// with it (and with SAS PROC CIMPORT / the FDA submission format). A char var's
/// NAMESTR length is its DECLARED length (Column.len from a LENGTH statement);
/// with no declaration the widest value stands in (min 1, BUG-xportmeta). Label,
/// format and informat ride the NAMESTR too. Numerics are 8-byte IBM floats.
/// ponytail: fixed timestamp in the header records (the reader ignores it; no
/// clock on this path).
pub fn write(a: std.mem.Allocator, ds: *const Dataset) Error![]const u8 {
    return writeReport(a, ds, null);
}

/// `write` + a diagnostics sink for the writer's loud paths
/// (BUG-xportwritefidelity): truncation WARNINGs, the out-of-range NOTE and
/// the refusal ERRORs land in `diags` (tests capture the reporter); with null
/// they print to stderr, SAS-log style. A REFUSED write (name collision, char
/// length > 32767) reports the ERROR and returns NotXport — no partial file.
pub fn writeReport(a: std.mem.Allocator, ds: *const Dataset, diags: ?*diag.Diagnostics) Error![]const u8 {
    const nvars = ds.columns.items.len;
    // per-var length + position; numerics 8, chars = declared length (≥ data max)
    const lens = try a.alloc(usize, nvars);
    var obs_len: usize = 0;
    for (ds.columns.items, 0..) |c, i| {
        if (c.type == .num) {
            lens[i] = 8;
        } else {
            var mx: usize = 1;
            for (ds.rows.items) |row| if (row[i] == .str) {
                mx = @max(mx, trimTrail(row[i].str).len);
            };
            // declared char LENGTH wins (BUG-xportmeta); the data max can only
            // ever WIDEN it — a value wider than declared must not truncate.
            lens[i] = @max(c.len orelse 0, mx);
            // F5: nlng is a u16 NAMESTR field and SAS caps char vars at 32767 —
            // refuse LOUDLY instead of @intCast-panicking the process.
            if (lens[i] > 32767) {
                loud(diags, .err, "XPORT: variable '{s}' has length {d}, over the V5 transport maximum character length 32767", .{ c.name, lens[i] });
                return error.NotXport;
            }
        }
        obs_len += lens[i];
        // F3: names >8 truncate to the 8-char NAMESTR field — warn per
        // truncation, and REFUSE when two variables collapse to the same field
        // (the file would silently merge them; one var's data would vanish).
        // ponytail: O(n²) pair scan — nvars is a 4-digit field, tiny.
        if (c.name.len > 8)
            loud(diags, .warning, "XPORT: variable name '{s}' truncated to 8 characters ('{s}')", .{ c.name, c.name[0..8] });
        for (ds.columns.items[0..i]) |p| {
            if (std.ascii.eqlIgnoreCase(p.name[0..@min(8, p.name.len)], c.name[0..@min(8, c.name.len)])) {
                loud(diags, .err, "XPORT: variables '{s}' and '{s}' share the 8-character NAMESTR name '{s}' — refusing to write a file that would merge them", .{ p.name, c.name, c.name[0..@min(8, c.name.len)] });
                return error.NotXport;
            }
        }
    }

    var buf: std.ArrayList(u8) = .empty;
    const dt = "01JAN60:00:00:00"; // 16-char SAS datetime placeholder

    // LIBRARY header + 2 real header records (SAS/version/OS + timestamps)
    try rec80(a, &buf, "HEADER RECORD*******LIBRARY HEADER RECORD!!!!!!!000000000000000000000000000000  ");
    try rec80(a, &buf, "SAS     SAS     SASLIB  9.4     openSAS                          " ++ dt);
    try rec80(a, &buf, dt ++ (" " ** 64));

    // MEMBER header (NAMESTR size 0140 at offset 74) + DSCRPTR header + descriptor
    try rec80(a, &buf, "HEADER RECORD*******MEMBER  HEADER RECORD!!!!!!!000000000000000001600000000140  ");
    try rec80(a, &buf, "HEADER RECORD*******DSCRPTR HEADER RECORD!!!!!!!000000000000000000000000000000  ");
    var mem: [8]u8 = "        ".*; // member name, ≤8, blank-padded (case preserved)
    @memcpy(mem[0..@min(8, ds.name.len)], ds.name[0..@min(8, ds.name.len)]);
    if (ds.name.len > 8) // F3: same loud truncation pattern as variable names
        loud(diags, .warning, "XPORT: member name '{s}' truncated to 8 characters ('{s}')", .{ ds.name, mem[0..] });
    try rec80(a, &buf, try std.fmt.allocPrint(a, "SAS     {s}SASDATA 9.4     openSAS                          {s}", .{ mem, dt }));
    // Second descriptor record (TS-140): modified datetime 0..16, 16 blanks,
    // the 40-char DATA SET LABEL at 32..72, the 8-char type at 72..80. The
    // label was written blank whatever the data set carried, so a label set
    // by PROC DATASETS MODIFY vanished from the transport file at rc 0.
    var dlabel: [40]u8 = (" " ** 40).*;
    if (ds.label) |l| {
        if (l.len > 40) loud(diags, .warning, "XPORT: label of data set '{s}' truncated to 40 characters", .{ds.name});
        @memcpy(dlabel[0..@min(40, l.len)], l[0..@min(40, l.len)]);
    }
    try rec80(a, &buf, try std.fmt.allocPrint(a, "{s}{s}{s}{s}", .{ dt, " " ** 16, dlabel, " " ** 8 }));

    // NAMESTR header — 4-digit variable count at offset 54
    try rec80(a, &buf, try std.fmt.allocPrint(a, "HEADER RECORD*******NAMESTR HEADER RECORD!!!!!!!000000{d:0>4}00000000000000000000  ", .{nvars}));

    // NAMESTR records: 140 bytes each (type, length, name, label, format,
    // informat, position — the TS-140 offsets in the file-top comment)
    const namestr_start = buf.items.len;
    var pos: usize = 0;
    for (ds.columns.items, 0..) |c, i| {
        var ns = [_]u8{0} ** 140;
        // GAP-xportio-low F12: TS-140's text fields are blank-padded ASCII —
        // a REAL SAS 9.1 NAMESTR (tests/programs/xport_read/inputs/te.xpt,
        // XP_PRO) blank-pads nlabel/nform/niform even when unset; only the
        // 88..140 tail is NUL. We NUL-padded all three — readable here, but
        // strict validators (Pinnacle 21, the actual submission gate) can
        // flag NUL text fields. Seed the three text fields to blanks; the
        // value writes below overwrite them.
        @memset(ns[16..56], ' '); // nlabel
        @memset(ns[56..64], ' '); // nform
        @memset(ns[72..80], ' '); // niform
        putBe16(ns[0..2], if (c.type == .num) 1 else 2); // ntype
        putBe16(ns[4..6], @intCast(lens[i])); // nlng
        putBe16(ns[6..8], @intCast(i + 1)); // nvar0 (1-based)
        var nm: [8]u8 = "        ".*; // ≤8, blank-padded (case preserved)
        @memcpy(nm[0..@min(8, c.name.len)], c.name[0..@min(8, c.name.len)]);
        @memcpy(ns[8..16], &nm);
        if (c.label) |l| { // nlabel: ≤40, blank-padded (v5 truncates longer)
            @memcpy(ns[16 .. 16 + @min(40, l.len)], l[0..@min(40, l.len)]);
            // GAP-xportio-low F11: a >40 label truncates — format-forced (the
            // v5 nlabel field IS 40; SAS labels run to 256) — but never
            // silently: same loud WARNING pattern as F3 names. House rule:
            // TS-140 does not say whether CPORT warns, and silent alteration
            // is the worst failure class.
            if (l.len > 40)
                loud(diags, .warning, "XPORT: label of variable '{s}' truncated to 40 characters", .{c.name});
        }
        if (c.format) |f| {
            if (putFmt(ns[56..64], ns[64..66], ns[66..68], f))
                loud(diags, .warning, "XPORT: format name in '{s}' truncated to 8 characters", .{f});
        }
        if (c.informat) |inf| {
            if (putFmt(ns[72..80], ns[80..82], ns[82..84], inf))
                loud(diags, .warning, "XPORT: informat name in '{s}' truncated to 8 characters", .{inf});
        }
        putBe32(ns[84..88], @intCast(pos)); // npos
        try buf.appendSlice(a, &ns);
        pos += lens[i];
    }
    // pad the NAMESTR section to an 80-byte boundary
    for (0..roundUp(buf.items.len, 80) - buf.items.len) |_| try buf.append(a, ' ');
    _ = namestr_start;

    // OBS header + the observations (char blank-padded, numeric IBM float)
    try rec80(a, &buf, "HEADER RECORD*******OBS     HEADER RECORD!!!!!!!000000000000000000000000000000  ");
    var out_of_range: usize = 0; // F2: values the S/360 exponent can't hold
    for (ds.rows.items) |row| {
        for (ds.columns.items, 0..) |c, i| {
            if (c.type == .num) {
                var f: [8]u8 = undefined;
                if (valueToIbm(&f, row[i])) out_of_range += 1;
                try buf.appendSlice(a, &f);
            } else {
                const s = if (row[i] == .str) trimTrail(row[i].str) else "";
                const n = @min(s.len, lens[i]);
                try buf.appendSlice(a, s[0..n]);
                for (0..lens[i] - n) |_| try buf.append(a, ' '); // blank-pad to length
            }
        }
    }
    // F2: ONE note per file, not one per cell — the values rode out as plain
    // missing, never exponent-wrapped to the opposite extreme.
    if (out_of_range > 0)
        loud(diags, .note, "XPORT: {d} numeric value(s) outside the IBM S/360 float range were written as missing", .{out_of_range});
    // pad the observation section to an 80-byte boundary with blanks
    if (obs_len > 0) for (0..roundUp(buf.items.len, 80) - buf.items.len) |_| try buf.append(a, ' ');
    return buf.items;
}

/// Append `s` as an exactly-80-byte record (truncated or blank-padded).
fn rec80(a: std.mem.Allocator, buf: *std.ArrayList(u8), s: []const u8) Error!void {
    const n = @min(s.len, 80);
    try buf.appendSlice(a, s[0..n]);
    for (0..80 - n) |_| try buf.append(a, ' ');
}

fn putBe16(b: []u8, v: u16) void {
    b[0] = @truncate(v >> 8);
    b[1] = @truncate(v);
}

/// Split an opensas format spec ("DOLLAR10.2", "$3.") into the NAMESTR triple:
/// 8-byte blank-padded name (char formats keep their `$`), width, decimals.
/// Names >8 chars truncate — the v5 field's own limit; returns true then so the
/// caller can WARN (F3).
fn putFmt(name_f: []u8, w_f: []u8, d_f: []u8, spec_text: []const u8) bool {
    const s = format.parseSpec(spec_text);
    @memset(name_f, ' ');
    var off: usize = 0;
    if (s.is_char and name_f.len > 0) {
        name_f[0] = '$';
        off = 1;
    }
    const n = @min(s.name.len, name_f.len - off);
    @memcpy(name_f[off .. off + n], s.name[0..n]);
    putBe16(w_f, @intCast(@min(s.w, 65535)));
    putBe16(d_f, @intCast(@min(s.d, 65535)));
    return s.name.len > n;
}

/// NAMESTR format triple → opensas spec text ("DOLLAR10.2", "$3.", "8.2"),
/// or null when no format is attached (blank name and zero width).
fn fmtSpec(a: std.mem.Allocator, name: []const u8, w: u16, d: u16) Error!?[]const u8 {
    if (name.len == 0 and w == 0) return null;
    if (d > 0) return try std.fmt.allocPrint(a, "{s}{d}.{d}", .{ name, w, d });
    if (w > 0) return try std.fmt.allocPrint(a, "{s}{d}.", .{ name, w });
    return try std.fmt.allocPrint(a, "{s}.", .{name});
}

fn putBe32(b: []u8, v: u32) void {
    b[0] = @truncate(v >> 24);
    b[1] = @truncate(v >> 16);
    b[2] = @truncate(v >> 8);
    b[3] = @truncate(v);
}

/// One loud diagnostic from the writer: into `diags` when a reporter is
/// threaded (tests capture it — never spawn an aborting process in a test),
/// else to stderr SAS-log style (main renders its own diags there too, and the
/// corpus diffs stdout only). Never silent.
fn loud(diags: ?*diag.Diagnostics, sev: diag.Severity, comptime fmt: []const u8, args: anytype) void {
    if (diags) |d| {
        d.report(sev, 0, fmt, args) catch {};
    } else {
        std.debug.print("{s}: " ++ fmt ++ "\n", .{sev.tag()} ++ args);
    }
}

/// f64 → 8-byte IBM System/360 hex float (the inverse of `ibmToValue`). A missing
/// value writes its TS-140 indicator in byte 0 with a zero mantissa — `.` for a
/// plain missing, the `_`/`A`–`Z` letter of a special missing (F1; the reader
/// already decodes these). 0 is all-zero bytes. Returns true when `v` falls
/// outside the S/360 range (biased exponent 0..127) — byte 0 is then `.`
/// (missing) and the caller logs ONE note per file (F2): masking the exponent
/// would silently wrap 1e300 into 5.5e-9 baked into the file.
fn valueToIbm(out: *[8]u8, v: Value) bool {
    @memset(out, 0);
    const x = switch (v) {
        .num => |n| n,
        .str => return false, // char field never routed here
    };
    if (std.math.isNan(x)) {
        const c = Value.missingChar(x); // '.' plain, 'A'–'Z'/'_' special
        out[0] = if (c == '_' or (c >= 'A' and c <= 'Z')) c else '.';
        return false;
    }
    if (x == 0) return false; // all-zero bytes
    if (!std.math.isFinite(x)) { // ±Inf — outside the S/360 range (F2)
        out[0] = '.';
        return true;
    }
    var ax = @abs(x);
    var e: i32 = 0; // value = frac · 16^e, frac ∈ [1/16, 1)
    while (ax >= 1.0) : (e += 1) ax /= 16.0;
    while (ax < 1.0 / 16.0) : (e -= 1) ax *= 16.0;
    var mant: u64 = @intFromFloat(@round(ax * 72057594037927936.0)); // 2^56
    if (mant >> 56 != 0) { // rounded up to 1.0 → carry into the exponent
        mant >>= 4;
        e += 1;
    }
    const biased = e + 64;
    if (biased < 0 or biased > 127) { // F2: guard BEFORE the field write — never mask
        out[0] = '.';
        return true;
    }
    const exp_field: u8 = @intCast(biased);
    out[0] = exp_field | (if (x < 0) @as(u8, 0x80) else 0);
    var i: usize = 7;
    while (i >= 1) : (i -= 1) {
        out[i] = @truncate(mant);
        mant >>= 8;
    }
    return false;
}

fn be16(b: []const u8) u16 {
    return (@as(u16, b[0]) << 8) | b[1];
}

fn parseNum(s: []const u8) ?usize {
    return std.fmt.parseInt(usize, std.mem.trim(u8, s, " "), 10) catch null;
}

fn trimTrail(s: []const u8) []const u8 {
    return std.mem.trimEnd(u8, s, " \x00");
}

fn roundUp(n: usize, m: usize) usize {
    return (n + m - 1) / m * m;
}

fn allBlank(rec: []const u8) bool {
    for (rec) |c| if (c != ' ' and c != 0) return false;
    return true;
}

/// IBM System/360 hex float (8 bytes, big-endian) → f64: sign · mantissa/2^56 ·
/// 16^(exp−64). A missing indicator (`.`/`_`/`A`-`Z`) in byte 0 with a zero
/// mantissa is a SAS missing; all-zero bytes are 0.
fn ibmToValue(f: *const [8]u8) Value {
    var rest_zero = true;
    for (f[1..8]) |b| {
        if (b != 0) rest_zero = false;
    }
    if (rest_zero) {
        if (f[0] == '.') return Value.missing;
        if (f[0] == '_' or (f[0] >= 'A' and f[0] <= 'Z')) return Value.specialMissing(f[0]);
        if (f[0] == 0) return .{ .num = 0 };
    }
    const sign: f64 = if (f[0] & 0x80 != 0) -1 else 1;
    const exp: i32 = @as(i32, @intCast(f[0] & 0x7f)) - 64;
    var mant: u64 = 0;
    for (f[1..8]) |b| mant = (mant << 8) | b;
    const frac = @as(f64, @floatFromInt(mant)) / 72057594037927936.0; // 2^56
    return .{ .num = sign * frac * std.math.pow(f64, 16, @as(f64, @floatFromInt(exp))) };
}

test "XPORT write → read round-trips columns, char/numeric values, and missing" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var ds = Dataset.init(a, "x");
    _ = try ds.addColumn("id", .num);
    _ = try ds.addColumn("name", .char);
    _ = try ds.addColumn("val", .num);
    try ds.appendRow(&.{ .{ .num = 1 }, .{ .str = "Alice" }, .{ .num = 3.5 } });
    try ds.appendRow(&.{ .{ .num = 2 }, .{ .str = "Bob" }, .{ .num = -0.25 } });
    try ds.appendRow(&.{ .{ .num = 3 }, .{ .str = "Cy" }, Value.missing });

    const bytes = try write(a, &ds);
    try t.expect(bytes.len % 80 == 0); // every section is 80-aligned
    const back = try read(a, bytes, "x2");

    try t.expectEqual(@as(usize, 3), back.columns.items.len);
    try t.expectEqualStrings("id", back.columns.items[0].name);
    try t.expectEqualStrings("name", back.columns.items[1].name);
    try t.expectEqualStrings("val", back.columns.items[2].name);
    try t.expect(back.columns.items[0].type == .num and back.columns.items[1].type == .char);
    try t.expectEqual(@as(usize, 3), back.rows.items.len);
    try t.expectEqual(@as(f64, 1), back.rows.items[0][0].num);
    try t.expectEqualStrings("Alice", back.rows.items[0][1].str);
    try t.expectEqual(@as(f64, 3.5), back.rows.items[0][2].num);
    try t.expectEqual(@as(f64, -0.25), back.rows.items[1][2].num);
    try t.expectEqualStrings("Cy", back.rows.items[2][1].str);
    try t.expect(back.rows.items[2][2].isMissing()); // numeric missing round-trips
}

test "XPORT round-trip keeps label/format/informat/declared char length (BUG-xportmeta)" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var ds = Dataset.init(a, "m");
    _ = try ds.addColumn("name", .char);
    _ = try ds.addColumn("grp", .char);
    _ = try ds.addColumn("wt", .num);
    ds.setLen("name", 20); // declared $20, data only needs 5
    ds.setLen("grp", 3);
    ds.setLabel("name", "Full Name");
    ds.setLabel("wt", "Weight (kg)");
    ds.setInformat("name", "$20.");
    ds.setFormat("wt", "8.2");
    try ds.appendRow(&.{ .{ .str = "Alice" }, .{ .str = "A" }, .{ .num = 45.5 } });

    const back = try read(a, try write(a, &ds), "m2");
    const cols = back.columns.items;
    try t.expectEqual(@as(?usize, 20), cols[0].len); // declared, not the data max 5
    try t.expectEqual(@as(?usize, 3), cols[1].len);
    try t.expectEqualStrings("Full Name", cols[0].label.?);
    try t.expectEqualStrings("Weight (kg)", cols[2].label.?);
    try t.expectEqualStrings("$20.", cols[0].informat.?);
    try t.expectEqualStrings("8.2", cols[2].format.?);
    try t.expect(cols[1].format == null and cols[1].label == null); // unset stays unset
    try t.expectEqualStrings("Alice", back.rows.items[0][0].str); // data still right
    try t.expectEqual(@as(f64, 45.5), back.rows.items[0][2].num);
}

test "XPORT write keeps special missings .A–.Z/._ on WRITE (BUG-xportwritefidelity F1)" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var ds = Dataset.init(a, "d");
    _ = try ds.addColumn("x", .num);
    try ds.appendRow(&.{Value.specialMissing('A')});
    try ds.appendRow(&.{Value.specialMissing('_')});
    try ds.appendRow(&.{Value.specialMissing('Z')});
    try ds.appendRow(&.{Value.missing});

    var diags = diag.Diagnostics.init(a);
    const back = try read(a, try writeReport(a, &ds, &diags), "d2");
    try t.expectEqual(@as(usize, 0), diags.count()); // clean write, nothing loud
    try t.expectEqual(@as(u8, 'A'), Value.missingChar(back.rows.items[0][0].num));
    try t.expectEqual(@as(u8, '_'), Value.missingChar(back.rows.items[1][0].num));
    try t.expectEqual(@as(u8, 'Z'), Value.missingChar(back.rows.items[2][0].num));
    try t.expectEqual(@as(u8, '.'), Value.missingChar(back.rows.items[3][0].num)); // plain stays plain
}

test "XPORT write: in-range IBM floats stay exact, out-of-range NOTE + missing (F2)" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // in-range precision LOCK (tick220-verified, must not regress): write →
    // read is bit-exact across the whole S/360 exponent range
    const keep = [_]f64{ 0.1, 1.0 / 3.0, 9007199254740991.0, 1e70, 5.4e-79, 7e75, -0.1, -7e75 };
    for (keep) |x| {
        var f: [8]u8 = undefined;
        try t.expect(!valueToIbm(&f, .{ .num = x }));
        try t.expectEqual(@as(u64, @bitCast(x)), @as(u64, @bitCast(ibmToValue(&f).num)));
    }
    // known encode vectors (the exact inverse of the ibmToValue decode test)
    var f: [8]u8 = undefined;
    try t.expect(!valueToIbm(&f, .{ .num = 1 }));
    try t.expectEqual([8]u8{ 0x41, 0x10, 0, 0, 0, 0, 0, 0 }, f);
    try t.expect(!valueToIbm(&f, .{ .num = 0.5 }));
    try t.expectEqual([8]u8{ 0x40, 0x80, 0, 0, 0, 0, 0, 0 }, f);

    // out-of-range: flagged, written as plain missing — never exponent-wrapped
    for ([_]f64{ 1e300, -1e300, 1e-300, std.math.inf(f64), -std.math.inf(f64) }) |x| {
        try t.expect(valueToIbm(&f, .{ .num = x }));
        try t.expectEqual([8]u8{ '.', 0, 0, 0, 0, 0, 0, 0 }, f);
    }

    // end-to-end: 1e300 in a file → ONE NOTE, read-back missing (not 5.5e-9)
    var ds = Dataset.init(a, "d");
    _ = try ds.addColumn("x", .num);
    try ds.appendRow(&.{.{ .num = 1e300 }});
    try ds.appendRow(&.{.{ .num = 2.5 }});
    var diags = diag.Diagnostics.init(a);
    const back = try read(a, try writeReport(a, &ds, &diags), "d2");
    try t.expectEqual(@as(usize, 1), diags.count());
    try t.expect(diags.list.items[0].severity == .note);
    try t.expect(std.mem.indexOf(u8, diags.list.items[0].message, "outside the IBM S/360 float range") != null);
    try t.expect(back.rows.items[0][0].isMissing());
    try t.expectEqual(@as(f64, 2.5), back.rows.items[1][0].num); // in-range neighbor unharmed
}

test "XPORT write: 8-char name truncation warns, collision refuses (F3)" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // collision: longname01/longname02 → both NAMESTR 'longname' → loud ERROR,
    // NO file (a duplicate-name file would silently merge the two vars)
    var ds = Dataset.init(a, "d");
    _ = try ds.addColumn("longname01", .num);
    _ = try ds.addColumn("longname02", .num);
    try ds.appendRow(&.{ .{ .num = 1 }, .{ .num = 2 } });
    var diags = diag.Diagnostics.init(a);
    try t.expectError(error.NotXport, writeReport(a, &ds, &diags));
    try t.expect(diags.hasErrors());
    try t.expect(std.mem.indexOf(u8, diags.list.items[diags.count() - 1].message, "merge") != null);

    // truncation alone: WARNING, the write still succeeds — no merge
    var ds2 = Dataset.init(a, "d");
    _ = try ds2.addColumn("longname01", .num);
    _ = try ds2.addColumn("ok", .num);
    try ds2.appendRow(&.{ .{ .num = 1 }, .{ .num = 2 } });
    var diags2 = diag.Diagnostics.init(a);
    const back = try read(a, try writeReport(a, &ds2, &diags2), "d2");
    try t.expectEqual(@as(usize, 1), diags2.count());
    try t.expect(diags2.list.items[0].severity == .warning);
    try t.expect(std.mem.indexOf(u8, diags2.list.items[0].message, "truncated") != null);
    try t.expectEqual(@as(usize, 2), back.columns.items.len);
    try t.expectEqual(@as(f64, 1), back.rows.items[0][0].num);
}

test "XPORT write: member and format names > 8 chars warn (F3)" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var ds = Dataset.init(a, "verylongmember");
    _ = try ds.addColumn("x", .num);
    ds.setFormat("x", "MYSUPERLONGFMT8.");
    try ds.appendRow(&.{.{ .num = 1 }});
    var diags = diag.Diagnostics.init(a);
    _ = try writeReport(a, &ds, &diags);
    try t.expectEqual(@as(usize, 2), diags.count()); // member + format
    try t.expect(diags.list.items[0].severity == .warning);
    try t.expect(diags.list.items[1].severity == .warning);
}

test "XPORT write: char length > 32767 refuses loudly, never panics (F5)" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var ds = Dataset.init(a, "d");
    _ = try ds.addColumn("big", .char);
    ds.setLen("big", 70000); // over the SAS 32767 char cap — was an @intCast panic
    try ds.appendRow(&.{.{ .str = "x" }});
    var diags = diag.Diagnostics.init(a);
    try t.expectError(error.NotXport, writeReport(a, &ds, &diags));
    try t.expect(diags.hasErrors());
    try t.expect(std.mem.indexOf(u8, diags.list.items[0].message, "32767") != null);
}

test "XPORT read stops at the member boundary — member 1 exact, no garbage rows (F7)" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // A multi-member stream: two single-member files concatenated (`cat a b`),
    // the doc-finder's repro. Member 1 = 100 rows; member 2's headers must NOT
    // decode as extra observations (they appended 9 garbage rows before).
    var m1 = Dataset.init(a, "big");
    _ = try m1.addColumn("i", .num);
    _ = try m1.addColumn("v", .num);
    for (1..101) |i| try m1.appendRow(&.{ .{ .num = @floatFromInt(i) }, .{ .num = @floatFromInt(i * 10) } });
    var m2 = Dataset.init(a, "two");
    _ = try m2.addColumn("w", .num);
    try m2.appendRow(&.{.{ .num = 99 }});
    const cat = try std.fmt.allocPrint(a, "{s}{s}", .{ try write(a, &m1), try write(a, &m2) });

    const back = try read(a, cat, "big");
    try t.expectEqual(@as(usize, 100), back.rows.items.len); // exactly member 1
    try t.expectEqual(@as(f64, 1), back.rows.items[0][0].num);
    try t.expectEqual(@as(f64, 1000), back.rows.items[99][1].num);

    // a 1-row member 1: its trailing pad is shorter than one obs record, so
    // the boundary scan (not the all-blank break) is what stops the walk
    var m3 = Dataset.init(a, "one");
    _ = try m3.addColumn("x", .num);
    try m3.appendRow(&.{.{ .num = 7 }});
    const cat2 = try std.fmt.allocPrint(a, "{s}{s}", .{ try write(a, &m3), try write(a, &m2) });
    const back2 = try read(a, cat2, "one");
    try t.expectEqual(@as(usize, 1), back2.rows.items.len);
    try t.expectEqual(@as(f64, 7), back2.rows.items[0][0].num);
}

test "XPORT read: a truncated file's partial trailing record is LOUD, never partial rows (GAP-xportio-low F13)" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // 100 rows × 2 numerics → obs_len 16, 1600 bytes (80-aligned, no padding).
    // The bytes are our own writer's — truncating VALID bytes cannot mirror a
    // writer bug; the assertion is purely about the reader refusing a cut.
    var ds = Dataset.init(a, "big");
    _ = try ds.addColumn("i", .num);
    _ = try ds.addColumn("v", .num);
    for (1..101) |k| try ds.appendRow(&.{ .{ .num = @floatFromInt(k) }, .{ .num = @floatFromInt(k * 10) } });
    const bytes = try write(a, &ds);
    const obs_start = bytes.len - 1600;

    // cut 5 bytes INTO the 100th observation (its IBM-float bytes are
    // non-blank): the whole READ fails — the surviving 99 rows are never
    // silently returned as if complete (the audit's repro: 100 rows cut to
    // 2/3 → 45 rows, exit 0).
    try t.expectError(error.NotXport, read(a, bytes[0 .. obs_start + 99 * 16 + 5], "big"));

    // a cut exactly on a record boundary is format-undetectable (v5 has no
    // observation count) — pinned as the known ceiling, not a feature
    const back = try read(a, bytes[0 .. obs_start + 99 * 16], "big");
    try t.expectEqual(@as(usize, 99), back.rows.items.len);

    // and the whole file still reads whole (control)
    try t.expectEqual(@as(usize, 100), (try read(a, bytes, "big")).rows.items.len);
}

test "XPORT write: unset NAMESTR text fields are blank-padded like a real SAS NAMESTR (GAP-xportio-low F12)" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // Byte basis: tests/programs/xport_read/inputs/te.xpt — a REAL SAS 9.1
    // (XP_PRO) transport file, not our own writer's output: unset
    // nlabel/nform/niform are BLANK-padded, only the 88..140 tail is NUL.
    var ds = Dataset.init(a, "d");
    _ = try ds.addColumn("x", .num); // no label, no format, no informat
    try ds.appendRow(&.{.{ .num = 1 }});
    const bytes = try write(a, &ds);
    const ns = bytes[640 .. 640 + 140]; // first NAMESTR (the offset read() uses)
    try t.expectEqualStrings("x       ", ns[8..16]); // name, blank-padded
    for (ns[16..56]) |b| try t.expectEqual(@as(u8, ' '), b); // nlabel blanks
    for (ns[56..64]) |b| try t.expectEqual(@as(u8, ' '), b); // nform blanks
    for (ns[72..80]) |b| try t.expectEqual(@as(u8, ' '), b); // niform blanks
    for (ns[88..140]) |b| try t.expectEqual(@as(u8, 0), b); // tail stays NUL
    // …and it still READS back clean (our reader tolerates either pad)
    const back = try read(a, bytes, "d2");
    try t.expect(back.columns.items[0].label == null and back.columns.items[0].format == null);
}

test "XPORT write: label > 40 chars warns and truncates at exactly 40 (GAP-xportio-low F11)" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var ds = Dataset.init(a, "d");
    _ = try ds.addColumn("x", .num);
    ds.setLabel("x", "A label that is definitely longer than forty characters total"); // 61
    try ds.appendRow(&.{.{ .num = 1 }});
    var diags = diag.Diagnostics.init(a);
    const back = try read(a, try writeReport(a, &ds, &diags), "d2");
    try t.expectEqual(@as(usize, 1), diags.count()); // loud, never silent
    try t.expect(diags.list.items[0].severity == .warning);
    try t.expect(std.mem.indexOf(u8, diags.list.items[0].message, "truncated to 40") != null);
    try t.expectEqual(@as(usize, 40), back.columns.items[0].label.?.len); // at the field
    try t.expectEqualStrings("A label that is definitely longer than f", back.columns.items[0].label.?);

    // a 40-char label is exactly at the field: no warning, kept whole
    var ds2 = Dataset.init(a, "d");
    _ = try ds2.addColumn("x", .num);
    ds2.setLabel("x", "A label that is definitely longer than f"); // 40
    try ds2.appendRow(&.{.{ .num = 1 }});
    var diags2 = diag.Diagnostics.init(a);
    const back2 = try read(a, try writeReport(a, &ds2, &diags2), "d2");
    try t.expectEqual(@as(usize, 0), diags2.count());
    try t.expectEqualStrings("A label that is definitely longer than f", back2.columns.items[0].label.?);
}

test "IBM hex float decode: known values and missings" {
    const t = std.testing;
    try t.expectEqual(@as(f64, 1), ibmToValue(&.{ 0x41, 0x10, 0, 0, 0, 0, 0, 0 }).num);
    try t.expectEqual(@as(f64, 2), ibmToValue(&.{ 0x41, 0x20, 0, 0, 0, 0, 0, 0 }).num);
    try t.expectEqual(@as(f64, -1), ibmToValue(&.{ 0xC1, 0x10, 0, 0, 0, 0, 0, 0 }).num);
    try t.expectEqual(@as(f64, 0), ibmToValue(&.{ 0, 0, 0, 0, 0, 0, 0, 0 }).num);
    try t.expect(ibmToValue(&.{ '.', 0, 0, 0, 0, 0, 0, 0 }).isMissing());
    // 0.5 = 8 · 16^-1 → 0x40 0x80 …
    try t.expectEqual(@as(f64, 0.5), ibmToValue(&.{ 0x40, 0x80, 0, 0, 0, 0, 0, 0 }).num);
}

test "XPORT round-trip keeps the data set label; over 40 chars warns and truncates" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var ds = Dataset.init(a, "dm");
    _ = try ds.addColumn("x", .num);
    ds.label = "Demographics";
    const bytes = try write(a, &ds);
    // the label sits at 32..72 of the second descriptor record (file offset 480)
    try t.expectEqualStrings("Demographics", trimTrail(bytes[480 + 32 .. 480 + 72]));
    const back = try read(a, bytes, "dm");
    try t.expectEqualStrings("Demographics", back.label.?);

    var plain = Dataset.init(a, "dm");
    _ = try plain.addColumn("x", .num);
    const back2 = try read(a, try write(a, &plain), "dm");
    try t.expect(back2.label == null); // unset stays unset

    var long = Dataset.init(a, "dm");
    _ = try long.addColumn("x", .num);
    long.label = "A data set label that is longer than forty characters";
    var diags = diag.Diagnostics.init(a);
    const back3 = try read(a, try writeReport(a, &long, &diags), "dm");
    try t.expectEqualStrings("A data set label that is longer than for", back3.label.?);
    try t.expect(diags.list.items.len == 1);
}

/// Re-frame a v5 `write` as v8: rename the five section headers and, when
/// `labels` is given, insert it (a LABELV8/LABELV9 section, already padded to
/// 80) right before the OBS header. Test-only: the writer emits v5.
/// The first member %XPT2LOC reads from `bytes` (D-038).
fn firstMember(a: std.mem.Allocator, bytes: []const u8) !*Dataset {
    const ms = try readLibrary(a, bytes);
    if (ms.len == 0) return error.NotXport;
    return ms[0];
}

fn asV8(a: std.mem.Allocator, v5: []const u8, labels: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    var p: usize = 0;
    while (p < v5.len) : (p += 80) {
        var rec: [80]u8 = undefined;
        @memcpy(&rec, v5[p .. p + 80]);
        if (std.mem.startsWith(u8, &rec, "HEADER RECORD*******")) {
            const pairs = [_][2][]const u8{ .{ "LIBRARY ", "LIBV8   " }, .{ "MEMBER  ", "MEMBV8  " }, .{ "DSCRPTR ", "DSCPTV8 " }, .{ "NAMESTR ", "NAMSTV8 " }, .{ "OBS     ", "OBSV8   " } };
            for (pairs) |pr| if (std.mem.eql(u8, rec[20..28], pr[0])) {
                @memcpy(rec[20..28], pr[1]);
                if (std.mem.eql(u8, pr[0], "OBS     ")) try out.appendSlice(a, labels);
            };
        }
        try out.appendSlice(a, &rec);
    }
    return out.items;
}

test "XPORT v8 read: LABELV9 restores a long name, a label over 40 and long format names" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var ds = Dataset.init(a, "lv9");
    _ = try ds.addColumn("short", .num);
    try ds.appendRow(&.{.{ .num = 3.5 }});
    try ds.appendRow(&.{.{ .num = -1 }});
    const v5 = try write(a, &ds);

    // One LABELV9 record (TS-140 v8 notes): var 1, name 18, label 50, format
    // 11, informat 10 — then the four texts, padded to 80.
    const name = "A_NAME_OVER_EIGHT_";
    const label = "L" ** 50;
    const fmt = "E8601DTFMT_";
    const ifmt = "ANYDTDTM_X";
    var sec: std.ArrayList(u8) = .empty;
    try sec.appendSlice(a, "HEADER RECORD*******LABELV9 HEADER RECORD!!!!!!!1" ++ " " ** 31);
    for ([_]u16{ 1, name.len, label.len, fmt.len, ifmt.len }) |v| try sec.appendSlice(a, &.{ @intCast(v >> 8), @truncate(v) });
    try sec.appendSlice(a, name ++ label ++ fmt ++ ifmt);
    while (sec.items.len % 80 != 0) try sec.append(a, ' ');

    const back = try firstMember(a, try asV8(a, v5, sec.items));
    const c = back.columns.items[0];
    try t.expectEqualStrings(name, c.name);
    try t.expectEqualStrings(label, c.label.?);
    try t.expect(std.mem.startsWith(u8, c.format.?, fmt));
    try t.expect(std.mem.startsWith(u8, c.informat.?, ifmt));
    // The OBSV8 count is zeros here (the v5 writer's header), so the reader
    // falls back to the v5 scan and still returns both rows.
    try t.expectEqual(@as(usize, 2), back.rows.items.len);
    try t.expectEqual(@as(f64, 3.5), back.rows.items[0][0].num);
}

/// A text-only member (a $4, b $6: 10-byte records) whose rows are `pat`,
/// one letter a row: 'x' a row with values, '_' an all-blank row.
fn textOnly(a: std.mem.Allocator, pat: []const u8) !Dataset {
    var ds = Dataset.init(a, "txt");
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

test "XPORT read (D-037): a text-only member keeps its blank records at the start and in the middle" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cases = [_][2][]const u8{
        .{ "_xx", "_,r2,r3," },
        .{ "x_x", "r1,_,r3," },
        .{ "x___x", "r1,_,_,_,r5," },
        .{ "_" ** 9 ++ "x", "_," ** 9 ++ "r10," },
    };
    for (cases) |c| {
        var ds = try textOnly(a, c[0]);
        const v5 = try write(a, &ds);
        try t.expectEqualStrings(c[1], try rowNames(a, try read(a, v5, "txt")));
        // %XPT2LOC on the v8 form with a zero OBSV8 count: the same rows here
        try t.expectEqualStrings(c[1], try rowNames(a, try firstMember(a, try asV8(a, v5, ""))));
    }
}

test "XPORT read (D-037): every closing all-blank record is dropped, as before D-037" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // 2 rows then 1 blank: 30 bytes in an 80-byte section, the blank is padding
    var d1 = try textOnly(a, "xx_");
    try t.expectEqualStrings("r1,r2,", try rowNames(a, try read(a, try write(a, &d1), "txt")));
    // 2 rows then 22 blank (240 bytes, past the last 80): all 22 dropped
    var d2 = try textOnly(a, "xx" ++ "_" ** 22);
    const back = try read(a, try write(a, &d2), "txt");
    try t.expectEqualStrings("r1,r2,", try rowNames(a, back));
    // a blank in the middle stays, the closing ones go
    var d3 = try textOnly(a, "x_x" ++ "_" ** 12);
    try t.expectEqualStrings("r1,_,r3,", try rowNames(a, try read(a, try write(a, &d3), "txt")));
    // a closing blank record over 80 bytes long is dropped too
    var ds = Dataset.init(a, "wide");
    _ = try ds.addColumn("c", .char);
    ds.setLen("c", 100);
    try ds.appendRow(&.{.{ .str = "v" }});
    try ds.appendRow(&.{.{ .str = "" }});
    try t.expectEqual(@as(usize, 1), (try read(a, try write(a, &ds), "wide")).rows.items.len);
    // an all-blank member reads no record
    var d4 = try textOnly(a, "_" ** 5);
    try t.expectEqual(@as(usize, 0), (try read(a, try write(a, &d4), "txt")).rows.items.len);
}

test "XPORT read (D-037): a member with a numeric column still stops at its first all-blank record" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var ds = Dataset.init(a, "mix");
    _ = try ds.addColumn("n", .num);
    _ = try ds.addColumn("c", .char);
    try ds.appendRow(&.{ .{ .num = 1 }, .{ .str = "a" } });
    try ds.appendRow(&.{ .{ .num = 0 }, .{ .str = "" } }); // all-zero bytes, then blanks
    try ds.appendRow(&.{ .{ .num = 3 }, .{ .str = "c" } });
    try t.expectEqual(@as(usize, 1), (try read(a, try write(a, &ds), "mix")).rows.items.len);
}

test "XPORT read (D-037): padding and short records: 79 bytes of padding, and a record length that does not divide the section" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // one 1-byte record, then exactly 79 bytes of padding: 1 record, not 2
    var one = Dataset.init(a, "one");
    _ = try one.addColumn("c", .char);
    one.setLen("c", 1);
    try one.appendRow(&.{.{ .str = "x" }});
    try t.expectEqual(@as(usize, 1), (try read(a, try write(a, &one), "one")).rows.items.len);
    // 27 records of 3 bytes (81) in a 160-byte section, all but the first
    // blank: 1 record (the closing blanks and the padding are dropped)
    var odd = Dataset.init(a, "odd");
    _ = try odd.addColumn("c", .char);
    odd.setLen("c", 3);
    try odd.appendRow(&.{.{ .str = "abc" }});
    for (0..26) |_| try odd.appendRow(&.{.{ .str = "" }});
    try t.expectEqual(@as(usize, 1), (try read(a, try write(a, &odd), "odd")).rows.items.len);
    // 26 blank records of 3 bytes then one with a value: all 27 are read
    var odd2 = Dataset.init(a, "odd");
    _ = try odd2.addColumn("c", .char);
    odd2.setLen("c", 3);
    for (0..26) |_| try odd2.appendRow(&.{.{ .str = "" }});
    try odd2.appendRow(&.{.{ .str = "abc" }});
    try t.expectEqual(@as(usize, 27), (try read(a, try write(a, &odd2), "odd")).rows.items.len);
}

test "XPORT v8 read (D-037): a stated count keeps a text-only member's closing blank records" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var ds = try textOnly(a, "xx" ++ "_" ** 22); // 24 records, 240 bytes
    const v8 = try asV8(a, try write(a, &ds), "");
    const obs_hdr = std.mem.indexOf(u8, v8, "HEADER RECORD*******OBSV8   ").?;
    @memcpy(v8[obs_hdr + 48 .. obs_hdr + 80], "             24                 ");
    try t.expectEqualStrings("r1,r2," ++ "_," ** 22, try rowNames(a, try firstMember(a, v8)));
}

test "XPORT read (D-037): bytes after a member read as before D-037; a member of the one class reads its records" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const Case = struct { pat: []const u8, tail: []const u8, want: ?[]const u8 };
    const crlf_run = ("\r\n" ++ " " ** 6) ** 12; // 96 bytes of line ends and blanks
    const cases = [_]Case{
        // not the class: as before (the padding record ends the member)
        .{ .pat = "xx", .tail = "\n", .want = "r1,r2," },
        .{ .pat = "xx", .tail = "\r\n", .want = "r1,r2," },
        .{ .pat = "xx", .tail = "\x00", .want = "r1,r2," },
        .{ .pat = "xx", .tail = "z", .want = "r1,r2," },
        .{ .pat = "xx", .tail = crlf_run, .want = "r1,r2," },
        // data filling its 80-byte blocks, then a line end: NotXport, as before
        .{ .pat = "xxxxxxxx", .tail = "\n", .want = null },
        .{ .pat = "xxxxxxxx", .tail = "\r\n", .want = null },
        // the class: every record to the last with a value, whatever blanks,
        // NULs, CRs or LFs follow
        .{ .pat = "x_x", .tail = "", .want = "r1,_,r3," },
        .{ .pat = "x_x", .tail = "\n", .want = "r1,_,r3," },
        .{ .pat = "x_x", .tail = "\x00", .want = "r1,_,r3," },
        .{ .pat = "x_x", .tail = crlf_run, .want = "r1,_,r3," },
        // the class, followed by a byte with a value not in whole blocks: as before
        .{ .pat = "x_x", .tail = "z", .want = "r1," },
    };
    for (cases) |c| {
        var ds = try textOnly(a, c.pat);
        const bytes = try std.fmt.allocPrint(a, "{s}{s}", .{ try write(a, &ds), c.tail });
        if (c.want) |w| {
            try t.expectEqualStrings(w, try rowNames(a, try read(a, bytes, "txt")));
        } else try t.expectError(error.NotXport, read(a, bytes, "txt"));
    }
    // an unpadded member of the class followed by another member: as before
    // (the misaligned header is not a boundary; the scan stops at the blank)
    var one = try textOnly(a, "x_x");
    const f1 = try write(a, &one);
    const data_at = std.mem.indexOf(u8, f1, "HEADER RECORD*******OBS     ").? + 80;
    var two = try textOnly(a, "xx");
    const f2 = try write(a, &two);
    const joined = try std.fmt.allocPrint(a, "{s}{s}", .{ f1[0 .. data_at + 30], f2[240..] });
    try t.expectEqualStrings("r1,", try rowNames(a, try read(a, joined, "txt")));
    // a member with a numeric column is read as before D-037
    var num = Dataset.init(a, "num");
    _ = try num.addColumn("n", .num);
    try num.appendRow(&.{.{ .num = 1 }});
    try num.appendRow(&.{.{ .num = 2 }});
    try t.expectEqual(@as(usize, 2), (try read(a, try std.fmt.allocPrint(a, "{s}\n", .{try write(a, &num)}), "num")).rows.items.len);
    const num80 = try std.fmt.allocPrint(a, "{s}{s}", .{ try write(a, &num), " " ** 80 });
    try t.expectEqual(@as(usize, 2), (try read(a, num80, "num")).rows.items.len);
}

test "XPORT v8 read: a stated OBSV8 count is exact, and a short file is LOUD" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var ds = Dataset.init(a, "cnt");
    _ = try ds.addColumn("x", .num);
    for (0..3) |i| try ds.appendRow(&.{.{ .num = @floatFromInt(i + 1) }});
    const v8 = try asV8(a, try write(a, &ds), "");
    // stamp "3" into the OBSV8 header's count field (bytes 48..80)
    const obs_hdr = std.mem.indexOf(u8, v8, "HEADER RECORD*******OBSV8   ").?;
    @memcpy(v8[obs_hdr + 48 .. obs_hdr + 80], "              3                 ");
    const back = try firstMember(a, v8);
    try t.expectEqual(@as(usize, 3), back.rows.items.len);
    // A count the bytes cannot hold is a damaged file, never fewer rows. An
    // overstated count that still fits inside the final 80-byte padding is
    // not detectable from the bytes.
    @memcpy(v8[obs_hdr + 48 .. obs_hdr + 80], "            100                 ");
    try t.expectError(error.NotXport, firstMember(a, v8));
}

test "XPORT v8 read: a file cut anywhere in its headers, NAMESTRs or LABELV8 is NotXport, never an out-of-bounds read" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var ds = Dataset.init(a, "cut");
    _ = try ds.addColumn("x", .num);
    _ = try ds.addColumn("c", .char);
    try ds.appendRow(&.{ .{ .num = 1 }, .{ .str = "ab" } });
    const label = "M" ** 60;
    var sec: std.ArrayList(u8) = .empty;
    try sec.appendSlice(a, "HEADER RECORD*******LABELV8 HEADER RECORD!!!!!!!1" ++ " " ** 31);
    for ([_]u16{ 1, 10, label.len }) |v| try sec.appendSlice(a, &.{ @intCast(v >> 8), @truncate(v) });
    try sec.appendSlice(a, "LONG_NAME_" ++ label);
    while (sec.items.len % 80 != 0) try sec.append(a, ' ');
    const full = try asV8(a, try write(a, &ds), sec.items);
    _ = try firstMember(a, full); // the uncut file reads

    const ns_hdr = std.mem.indexOf(u8, full, "HEADER RECORD*******NAMSTV8 ").?;
    const lab_hdr = std.mem.indexOf(u8, full, "HEADER RECORD*******LABELV8 ").?;
    const obs_hdr = std.mem.indexOf(u8, full, "HEADER RECORD*******OBSV8   ").?;
    // every cut from the NAMSTV8 header to the end of the OBSV8 header: the
    // NAMSTV8 header, both NAMESTRs, their padding, the LABELV8 header, its
    // record and padding, and every length 0..79 into the final header record
    var cut = ns_hdr;
    while (cut < obs_hdr + 80) : (cut += 1)
        try t.expectError(error.NotXport, firstMember(a, full[0..cut]));
    try t.expect(lab_hdr > ns_hdr and obs_hdr > lab_hdr); // the sweep spans all three
}

test "XPORT read: a short numeric (LENGTH 3) keeps its high-order bytes; length 0 or over 8 is NotXport" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var ds = Dataset.init(a, "sn");
    _ = try ds.addColumn("x", .num);
    try ds.appendRow(&.{.{ .num = 2 }}); // IBM 41 20 00 00 00 00 00 00
    try ds.appendRow(&.{.{ .num = -0.5 }}); // IBM C0 80 00 …
    const full = try write(a, &ds);
    // Re-pack as a 3-byte numeric: NAMESTR nlng 8 → 3, observations 3 bytes
    // each (the high-order bytes), blank padding to 80.
    const obs_hdr = std.mem.indexOf(u8, full, "HEADER RECORD*******OBS     ").?;
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, full[0 .. obs_hdr + 80]);
    out.items[640 + 4] = 0;
    out.items[640 + 5] = 3;
    for (0..2) |r| try out.appendSlice(a, full[obs_hdr + 80 + r * 8 ..][0..3]);
    while (out.items.len % 80 != 0) try out.append(a, ' ');
    const back = try read(a, out.items, "sn");
    try t.expectEqual(@as(usize, 2), back.rows.items.len);
    try t.expectEqual(@as(f64, 2), back.rows.items[0][0].num);
    try t.expectEqual(@as(f64, -0.5), back.rows.items[1][0].num);

    out.items[640 + 5] = 9; // a 9-byte numeric is not XPORT
    try t.expectError(error.NotXport, read(a, out.items, "sn"));
    out.items[640 + 5] = 0; // nor a 0-byte one
    try t.expectError(error.NotXport, read(a, out.items, "sn"));
}

test "XPORT engine (D-038): a version 8 file is error.Version8, a version 5 file reads as before" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var ds = try textOnly(a, "xx");
    const v5 = try write(a, &ds);
    try t.expectEqualStrings("r1,r2,", try rowNames(a, try read(a, v5, "txt")));
    try t.expectError(error.Version8, read(a, try asV8(a, v5, ""), "txt"));
    // the header alone decides it, also on a file cut short
    try t.expectError(error.Version8, read(a, (try asV8(a, v5, ""))[0..80], "txt"));
}

test "%XPT2LOC (D-038): the published macro's count of observations" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // 10-byte records, no count: floor(240 / 10) = 24 records, of which the
    // blank ones inside the last 80-byte record (records 17..24) are dropped
    // from the end; the blank records 3..16 before it are kept
    var d1 = try textOnly(a, "xx" ++ "_" ** 22);
    try t.expectEqualStrings("r1,r2," ++ "_," ** 14, try rowNames(a, try firstMember(a, try write(a, &d1))));
    try t.expectEqualStrings("r1,r2," ++ "_," ** 14, try rowNames(a, try firstMember(a, try asV8(a, try write(a, &d1), ""))));
    // a value in the last 80-byte record stops the drop there
    var d2 = try textOnly(a, "x" ++ "_" ** 17 ++ "x" ++ "_" ** 2);
    try t.expectEqual(@as(usize, 19), (try firstMember(a, try write(a, &d2))).rows.items.len);
    // a record of 80 bytes or more: nothing is dropped, blank records kept
    var wide = Dataset.init(a, "wide");
    _ = try wide.addColumn("c", .char);
    wide.setLen("c", 100);
    try wide.appendRow(&.{.{ .str = "v" }});
    try wide.appendRow(&.{.{ .str = "" }});
    try t.expectEqual(@as(usize, 2), (try firstMember(a, try write(a, &wide))).rows.items.len);
    // a member with a numeric column reads past an all-blank-and-zero record
    var mix = Dataset.init(a, "mix");
    _ = try mix.addColumn("n", .num);
    _ = try mix.addColumn("c", .char);
    try mix.appendRow(&.{ .{ .num = 1 }, .{ .str = "a" } });
    try mix.appendRow(&.{ .{ .num = 0 }, .{ .str = "" } });
    try mix.appendRow(&.{ .{ .num = 3 }, .{ .str = "c" } });
    try t.expectEqual(@as(usize, 3), (try firstMember(a, try write(a, &mix))).rows.items.len);
    // a zero number is zero bytes, not blanks: a closing record holding 0
    // is kept (the engine ends the member at it)
    var zero = Dataset.init(a, "zero");
    _ = try zero.addColumn("n", .num);
    try zero.appendRow(&.{.{ .num = 5 }});
    try zero.appendRow(&.{.{ .num = 0 }});
    try t.expectEqual(@as(usize, 2), (try firstMember(a, try write(a, &zero))).rows.items.len);
    try t.expectEqual(@as(usize, 1), (try read(a, try write(a, &zero), "zero")).rows.items.len);
    // bytes after the last whole 80-byte record are not read
    const tailed = try std.fmt.allocPrint(a, "{s}\n", .{try write(a, &mix)});
    try t.expectEqual(@as(usize, 3), (try firstMember(a, tailed)).rows.items.len);
}

test "%XPT2LOC (D-038): every member, by its own name; not a transport file is no member" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var one = try textOnly(a, "xx");
    one.name = "first";
    var two = Dataset.init(a, "second");
    _ = try two.addColumn("n", .num);
    try two.appendRow(&.{.{ .num = 7 }});
    const f1 = try write(a, &one);
    const f2 = try write(a, &two);
    // a library of two members: the second file's members after the first's
    const lib = try std.fmt.allocPrint(a, "{s}{s}", .{ f1, f2[240..] });
    const ms = try readLibrary(a, lib);
    try t.expectEqual(@as(usize, 2), ms.len);
    try t.expectEqualStrings("first", ms[0].name);
    try t.expectEqualStrings("second", ms[1].name);
    try t.expectEqual(@as(usize, 2), ms[0].rows.items.len);
    try t.expectEqual(@as(f64, 7), ms[1].rows.items[0][0].num);
    // the engine still serves only the first member
    try t.expectEqual(@as(usize, 2), (try read(a, lib, "first")).rows.items.len);
    try t.expectEqual(@as(usize, 0), (try readLibrary(a, "not a transport file")).len);
    // a damaged member is NotXport
    try t.expectError(error.NotXport, readLibrary(a, lib[0 .. lib.len - 85]));
}
