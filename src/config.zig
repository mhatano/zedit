const std = @import("std");
const builtin = @import("builtin");

pub const Config = struct {
    font_name: ?[]u8 = null,
    font_height: i16 = 18,
    root_dir: ?[]u8 = null,
    explorer_width: usize = 26,
    explorer_visible: bool = true,
    window_x: ?i32 = null,
    window_y: ?i32 = null,
    window_w: ?i32 = null,
    window_h: ?i32 = null,
    window_maximized: bool = false,

    pub fn deinit(self: *Config, allocator: std.mem.Allocator) void {
        if (self.font_name) |f| allocator.free(f);
        if (self.root_dir) |d| allocator.free(d);
        self.* = .{};
    }

    pub fn setFontName(self: *Config, allocator: std.mem.Allocator, name: []const u8) !void {
        const dup = try allocator.dupe(u8, name);
        if (self.font_name) |old| allocator.free(old);
        self.font_name = dup;
    }

    pub fn setRootDir(self: *Config, allocator: std.mem.Allocator, dir: []const u8) !void {
        const dup = try allocator.dupe(u8, dir);
        if (self.root_dir) |old| allocator.free(old);
        self.root_dir = dup;
    }

    pub fn getConfigFilePathAlloc(allocator: std.mem.Allocator) ?[]u8 {
        // 1. Next to the executable (portable zedit.ini) if the directory is writable or zedit.ini already exists
        if (std.fs.selfExeDirPathAlloc(allocator)) |exe_dir| {
            defer allocator.free(exe_dir);
            if (std.fs.path.join(allocator, &.{ exe_dir, "zedit.ini" })) |exe_ini| {
                if (std.fs.cwd().access(exe_ini, .{})) |_| {
                    return exe_ini;
                } else |_| {}
                // Test if we can create/ stick with exe_ini unless on read-only path
                if (builtin.os.tag == .windows) {
                    return exe_ini;
                }
                allocator.free(exe_ini);
            } else |_| {}
        } else |_| {}

        // 2. Fallback to APPDATA (Windows) or XDG_CONFIG_HOME / HOME (Unix)
        if (builtin.os.tag == .windows) {
            if (std.process.getEnvVarOwned(allocator, "APPDATA")) |appdata| {
                defer allocator.free(appdata);
                return std.fs.path.join(allocator, &.{ appdata, "zedit.ini" }) catch null;
            } else |_| {}
        } else {
            if (std.process.getEnvVarOwned(allocator, "HOME")) |home| {
                defer allocator.free(home);
                return std.fs.path.join(allocator, &.{ home, ".zedit.ini" }) catch null;
            } else |_| {}
        }
        return allocator.dupe(u8, "zedit.ini") catch null;
    }

    pub fn load(allocator: std.mem.Allocator) Config {
        var cfg = Config{};
        const path = getConfigFilePathAlloc(allocator) orelse return cfg;
        defer allocator.free(path);

        const file = std.fs.cwd().openFile(path, .{}) catch return cfg;
        defer file.close();
        const raw = file.readToEndAlloc(allocator, 64 * 1024) catch return cfg;
        defer allocator.free(raw);

        cfg.parseText(allocator, raw);
        return cfg;
    }

    pub fn parseText(self: *Config, allocator: std.mem.Allocator, text: []const u8) void {
        var lines = std.mem.splitScalar(u8, text, '\n');
        while (lines.next()) |raw_line| {
            const line = std.mem.trim(u8, raw_line, " \t\r");
            if (line.len == 0 or line[0] == '#' or line[0] == ';') continue;
            const eq = std.mem.indexOfScalar(u8, line, '=') orelse continue;
            const key = std.mem.trim(u8, line[0..eq], " \t");
            const val = std.mem.trim(u8, line[eq + 1 ..], " \t");
            if (val.len == 0) continue;

            if (std.mem.eql(u8, key, "font_name")) {
                self.setFontName(allocator, val) catch {};
            } else if (std.mem.eql(u8, key, "font_height")) {
                if (std.fmt.parseInt(i16, val, 10)) |v| {
                    self.font_height = std.math.clamp(v, 10, 42);
                } else |_| {}
            } else if (std.mem.eql(u8, key, "root_dir")) {
                self.setRootDir(allocator, val) catch {};
            } else if (std.mem.eql(u8, key, "explorer_width")) {
                if (std.fmt.parseInt(usize, val, 10)) |v| {
                    self.explorer_width = std.math.clamp(v, 16, 120);
                } else |_| {}
            } else if (std.mem.eql(u8, key, "explorer_visible")) {
                self.explorer_visible = std.mem.eql(u8, val, "1") or std.ascii.eqlIgnoreCase(val, "true");
            } else if (std.mem.eql(u8, key, "window_x")) {
                if (std.fmt.parseInt(i32, val, 10)) |v| self.window_x = v else |_| {}
            } else if (std.mem.eql(u8, key, "window_y")) {
                if (std.fmt.parseInt(i32, val, 10)) |v| self.window_y = v else |_| {}
            } else if (std.mem.eql(u8, key, "window_w")) {
                if (std.fmt.parseInt(i32, val, 10)) |v| {
                    if (v >= 240 and v <= 16384) self.window_w = v;
                } else |_| {}
            } else if (std.mem.eql(u8, key, "window_h")) {
                if (std.fmt.parseInt(i32, val, 10)) |v| {
                    if (v >= 160 and v <= 16384) self.window_h = v;
                } else |_| {}
            } else if (std.mem.eql(u8, key, "window_maximized")) {
                self.window_maximized = std.mem.eql(u8, val, "1") or std.ascii.eqlIgnoreCase(val, "true");
            }
        }
    }

    pub fn formatText(self: *const Config, allocator: std.mem.Allocator) ![]u8 {
        var out = std.ArrayList(u8).init(allocator);
        errdefer out.deinit();
        const w = out.writer();
        try w.writeAll("# zedit configuration (automatically saved on exit)\n");
        if (self.font_name) |fnm| {
            try w.print("font_name={s}\n", .{fnm});
        }
        try w.print("font_height={d}\n", .{self.font_height});
        if (self.root_dir) |dir| {
            try w.print("root_dir={s}\n", .{dir});
        }
        try w.print("explorer_width={d}\n", .{self.explorer_width});
        try w.print("explorer_visible={d}\n", .{if (self.explorer_visible) @as(u8, 1) else 0});
        if (self.window_x) |wx| try w.print("window_x={d}\n", .{wx});
        if (self.window_y) |wy| try w.print("window_y={d}\n", .{wy});
        if (self.window_w) |ww| try w.print("window_w={d}\n", .{ww});
        if (self.window_h) |wh| try w.print("window_h={d}\n", .{wh});
        try w.print("window_maximized={d}\n", .{if (self.window_maximized) @as(u8, 1) else 0});
        return out.toOwnedSlice();
    }

    pub fn save(self: *const Config, allocator: std.mem.Allocator) void {
        const text = self.formatText(allocator) catch return;
        defer allocator.free(text);

        if (getConfigFilePathAlloc(allocator)) |path| {
            defer allocator.free(path);
            if (std.fs.cwd().createFile(path, .{ .truncate = true })) |file| {
                defer file.close();
                file.writeAll(text) catch {};
                return;
            } else |_| {}
        }

        // Fallback on Windows if exe directory is not writable: write to %APPDATA%\zedit.ini
        if (builtin.os.tag == .windows) {
            if (std.process.getEnvVarOwned(allocator, "APPDATA")) |appdata| {
                defer allocator.free(appdata);
                if (std.fs.path.join(allocator, &.{ appdata, "zedit.ini" })) |alt_path| {
                    defer allocator.free(alt_path);
                    if (std.fs.cwd().createFile(alt_path, .{ .truncate = true })) |file| {
                        defer file.close();
                        file.writeAll(text) catch {};
                    } else |_| {}
                } else |_| {}
            } else |_| {}
        }
    }
};

test "Config INI round-trip serialization and parsing" {
    const allocator = std.testing.allocator;
    var cfg = Config{
        .font_height = 20,
        .explorer_width = 32,
        .explorer_visible = true,
        .window_x = 140,
        .window_y = 90,
        .window_w = 1280,
        .window_h = 800,
        .window_maximized = true,
    };
    defer cfg.deinit(allocator);
    try cfg.setFontName(allocator, "BIZ UDGothic");
    try cfg.setRootDir(allocator, "C:\\Users\\test\\project");

    const serialized = try cfg.formatText(allocator);
    defer allocator.free(serialized);

    var loaded = Config{};
    defer loaded.deinit(allocator);
    loaded.parseText(allocator, serialized);

    try std.testing.expectEqualStrings("BIZ UDGothic", loaded.font_name.?);
    try std.testing.expectEqual(@as(i16, 20), loaded.font_height);
    try std.testing.expectEqualStrings("C:\\Users\\test\\project", loaded.root_dir.?);
    try std.testing.expectEqual(@as(usize, 32), loaded.explorer_width);
    try std.testing.expectEqual(true, loaded.explorer_visible);
    try std.testing.expectEqual(@as(i32, 140), loaded.window_x.?);
    try std.testing.expectEqual(@as(i32, 90), loaded.window_y.?);
    try std.testing.expectEqual(@as(i32, 1280), loaded.window_w.?);
    try std.testing.expectEqual(@as(i32, 800), loaded.window_h.?);
    try std.testing.expectEqual(true, loaded.window_maximized);
}
