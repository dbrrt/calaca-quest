//! What lies over the picture: coins, hearts, words and buttons for fingers.

const std = @import("std");
const zenity = @import("zenity");
const geo = @import("geo.zig");
const Game = @import("Game.zig");
const cities = @import("cities.zig");
const calaca = @import("calaca.zig");
const hex = geo.hex;
const Rect = zenity.Rect;

const cream = hex(0xfff4dc);
const gold = hex(0xffc132);
const pink = hex(0xf0288f);
const ink = hex(0x1b0f1e);

/// Where the buttons for fingers are, in points from the bottom right, and how large.
pub const jump_button = [3]f32{ 84, 96, 46 };
pub const strike_button = [3]f32{ 186, 70, 40 };

fn pauseScale(w: f32, h: f32, scale: f32) f32 {
    return scale * std.math.clamp(@min(w / scale / 900, h / scale / 560), 0.6, 1.6);
}

/// Where the volume bar sits, in pixels: left, top, width, height.
pub fn volumeBar(w: f32, h: f32, scale: f32) [4]f32 {
    const s = pauseScale(w, h, scale);
    return .{ w / 2 - 160 * s, h * 0.1 + 78 * s, 320 * s, 18 * s };
}

pub fn volumeAt(w: f32, h: f32, scale: f32, at: [2]f32) ?f32 {
    const b = volumeBar(w, h, scale);
    if (at[0] < b[0] - 8 or at[0] > b[0] + b[2] + 8) return null;
    if (at[1] < b[1] - 16 or at[1] > b[1] + b[3] + 16) return null;
    return std.math.clamp((at[0] - b[0]) / b[2], 0, 1);
}

pub fn resumeAt(w: f32, h: f32, scale: f32, at: [2]f32) bool {
    const s = pauseScale(w, h, scale);
    const y = h * 0.1 + 328 * s;
    return at[0] > w / 2 - 180 * s and at[0] < w / 2 + 180 * s and at[1] > y - 8 * s and at[1] < y + 40 * s;
}

const Pen = struct {
    g: *Game,
    w: f32,
    h: f32,
    /// Pixels in a point.
    s: f32,

    fn words(p: Pen, string: []const u8, x: f32, y: f32, size: f32, color: zenity.Vec3, opacity: f32, alignment: zenity.text.Alignment) !void {
        if (opacity <= 0) return;
        const o: zenity.text.Options = .{ .font = &p.g.font.font, .size = size * p.s, .alignment = alignment };
        const drop = @max(1.5, size * 0.06) * p.s;
        try zenity.text.draw(p.g.gpa, &p.g.rects, string, .{ x + drop * 0.6, y + drop }, .{ ink.x, ink.y, ink.z, 0.85 * opacity }, Rect.everywhere, o);
        try zenity.text.draw(p.g.gpa, &p.g.rects, string, .{ x, y }, .{ color.x, color.y, color.z, opacity }, Rect.everywhere, o);
    }

    fn box(p: Pen, x: f32, y: f32, w: f32, h: f32, color: zenity.Vec3, opacity: f32, radius: f32) !void {
        try p.g.rects.append(p.g.gpa, .{ .min = .{ x, y }, .max = .{ x + w, y + h }, .color = .{ color.x, color.y, color.z, opacity }, .radius = radius });
    }

    fn circle(p: Pen, x: f32, y: f32, r: f32, color: zenity.Vec3, opacity: f32) !void {
        try p.box(x - r, y - r, 2 * r, 2 * r, color, opacity, r);
    }

    fn coin(p: Pen, x: f32, y: f32, r: f32) !void {
        try p.circle(x, y + r * 0.12, r, ink, 0.6);
        try p.circle(x, y, r, hex(0xffd65a), 1);
        try p.circle(x, y, r * 0.8, hex(0xe8a51c), 1);
        try p.circle(x, y - r * 0.08, r * 0.45, hex(0xffd65a), 1);
        try p.box(x - r * 0.22, y + r * 0.15, r * 0.44, r * 0.4, hex(0xffd65a), 1, r * 0.08);
        for ([_]f32{ -1, 1 }) |d| try p.circle(x + d * r * 0.18, y - r * 0.05, r * 0.12, hex(0x6b3a08), 1);
    }
};

pub fn draw(g: *Game, w: f32, h: f32, scale: f32) !void {
    // Smaller on small screens.
    const s = scale * std.math.clamp(@min(w / scale / 900, h / scale / 560), 0.6, 1.6);
    const p: Pen = .{ .g = g, .w = w, .h = h, .s = s };
    const middle = w / 2;
    switch (g.phase) {
        .title => {
            try p.box(0, 0, w, h, ink, 0.18, 0);
            const y = h * 0.07 + 5 * s * @sin(g.time * 1.6);
            try p.words("CALACA QUEST", middle, y, 92, gold, 1, .center);
            try p.words("Five Mexican cities, four skeletons, a pile of coins", middle, y + 104 * s, 24, cream, 1, .center);
            const chosen = calaca.look(g.character);
            try p.box(24 * s, h * 0.42, 320 * s, 118 * s, ink, 0.45, 16 * s);
            try p.words(chosen.name, 40 * s, h * 0.42 + 12 * s, 32, gold, 1, .left);
            try p.words(chosen.blurb, 40 * s, h * 0.42 + 52 * s, 16, cream, 1, .left);
            try p.words(if (g.touch) "Tap the sides to choose" else "A and D choose", 40 * s, h * 0.42 + 82 * s, 16, cream, 0.85, .left);
            const blink = 0.65 + 0.35 * @sin(g.time * 4);
            try p.words(if (g.touch) "Tap to play" else "Click or press Enter to play", middle, h - 128 * s, 36, cream, blink, .center);
            if (!g.touch) try p.words("WASD move   Right click run   Space jump   Click swing   Tab map   P pause", middle, h - 62 * s, 19, cream, 0.9, .center);
            return;
        },
        .won => {
            try p.box(0, 0, w, h, ink, 0.3, 0);
            try p.words("¡VIVA LA CALACA!", middle, h * 0.1, 82, gold, 1, .center);
            var buffer: [160]u8 = undefined;
            const seconds: u32 = @intFromFloat(g.clock);
            const line = try std.fmt.bufPrint(&buffer, "{d} coins and {d} enemies in {d}:{d:0>2}", .{ g.total_coins, g.foes_beaten, seconds / 60, seconds % 60 });
            try p.words(line, middle, h * 0.1 + 100 * s, 32, cream, 1, .center);
            if (g.phase_time > 1.5) try p.words(if (g.touch) "Tap to play again" else "Press Enter to play again", middle, h - 100 * s, 32, cream, 0.7 + 0.3 * @sin(g.time * 4), .center);
            return;
        },
        else => {},
    }

    const t = g.theme();
    var buffer: [160]u8 = undefined;
    // Coins.
    const pop = 1 + 0.25 * g.coin_flash;
    try p.box(16 * s, 16 * s, 190 * s, 52 * s, ink, 0.45, 26 * s);
    try p.coin(44 * s, 42 * s, 20 * s * pop);
    const enough = g.purse >= t.goal;
    const count = try std.fmt.bufPrint(&buffer, "{d} / {d}", .{ g.purse, t.goal });
    try p.words(count, 76 * s, 23 * s, 32, if (enough) gold else cream, 1, .left);
    // Health.
    const wide = 40 * s;
    try p.box(w - (Game.max_health * 40 + 34) * s, 16 * s, (Game.max_health * 40 + 18) * s, 52 * s, ink, 0.45, 26 * s);
    for (0..Game.max_health) |i| {
        const full = i < g.player.health;
        const beat = if (full and g.player.health == 1) 3 * s * @sin(g.time * 10) else 0;
        const x = w - 25 * s - @as(f32, @floatFromInt(Game.max_health - i)) * wide;
        const c = if (full) pink else hex(0x6a5a66);
        try g.rects.append(g.gpa, .{ .min = .{ x - beat, 23 * s - beat }, .max = .{ x + 38 * s + beat, 61 * s + beat }, .color = .{ c.x, c.y, c.z, if (full) 1 else 0.5 }, .texture = g.textures.getPtr(.heart) });
    }

    // The name of the city, for a while.
    const age = g.city_time;
    const shown = @min(1, @min(age * 1.5 - 0.6, (6 - age) * 0.8));
    try p.words(t.name, middle, h * 0.2, 74, gold, shown, .center);
    try p.words(t.greeting, middle, h * 0.2 + 84 * s, 25, cream, shown, .center);
    if (age > 6 and age < 13) {
        const o = @min(1, @min((age - 6) * 1.5, (13 - age) * 1.5));
        try p.words(t.mission, middle, h * 0.2, 25, cream, o, .center);
    }
    if (g.phase == .playing or g.phase == .paused) {
        try mission(p, t);
        if (!g.show_map) try radar(p, false);
    }
    if (g.show_map and g.phase == .playing) try radar(p, true);
    if (g.arch_open and g.phase == .playing) {
        try p.words("The arch is open! Follow the light", middle, 26 * s, 28, gold, 0.8 + 0.2 * @sin(g.time * 5), .center);
        try pointer(p);
    } else if (enough and g.phase == .playing) {
        try p.words("The coins are enough. Finish the mission to open the arch", middle, 26 * s, 24, cream, 0.9, .center);
    }
    if (g.player.dead != null) try p.words("¡Ay, mis huesos!", middle, h * 0.35, 64, pink, 1, .center);
    if (g.hurt_flash > 0) try p.box(0, 0, w, h, hex(0xd0102a), 0.28 * g.hurt_flash, 0);

    if (g.touch) for ([_][3]f32{ jump_button, strike_button }, [_][]const u8{ "Jump", "Hit" }) |b, name| {
        // These use the same points as the input does, whatever the size of the rest.
        const x = w - b[0] * scale;
        const y = h - b[1] * scale;
        try p.circle(x, y, b[2] * scale, ink, 0.4);
        try p.circle(x, y, (b[2] - 4) * scale, cream, 0.22);
        try p.words(name, x, y - 11 * s, 20, cream, 1, .center);
    };

    if (g.phase == .paused) {
        try p.box(0, 0, w, h, ink, 0.6, 0);
        const top = h * 0.1;
        try p.words("Paused", middle, top, 56, gold, 1, .center);
        try p.words("Sound", middle, top + 52 * s, 22, cream, 1, .center);
        const bar = volumeBar(w, h, scale);
        try p.box(bar[0], bar[1], bar[2], bar[3], hex(0x3a2a38), 0.9, 9 * s);
        const fill = bar[2] * (if (g.muted) 0 else g.volume);
        if (fill > 2) try p.box(bar[0], bar[1], fill, bar[3], gold, 1, 9 * s);
        const pct = try std.fmt.bufPrint(&buffer, "{d}%", .{@as(u32, @intFromFloat(@round((if (g.muted) 0 else g.volume) * 100)))});
        try p.words(pct, middle, bar[1] + 24 * s, 18, cream, 1, .center);
        try keys(p, top + 128 * s);
        try p.words(if (g.touch) "Tap here to go on" else "Enter or P to go on    Left and Right change the sound", middle, top + 328 * s, 22, cream, 1, .center);
    }
    // Black while cities change.
    const dark = if (g.phase == .leaving) @min(1, g.phase_time) else @max(0, 1 - age * 1.6);
    if (dark > 0 and (g.phase == .leaving or g.city_index > 0)) try p.box(0, 0, w, h, .zero, dark, 0);
}

fn keys(p: Pen, y0: f32) !void {
    const s = p.s;
    const touch_rows = [_][2][]const u8{
        .{ "Move", "left half of the screen" },
        .{ "Look", "right half" },
        .{ "Run", "push further" },
        .{ "Jump", "Jump" },
        .{ "Swing", "Hit" },
        .{ "Map", "tap the small map" },
    };
    const key_rows = [_][2][]const u8{
        .{ "Move", "WASD or arrows" },
        .{ "Look", "mouse, or Q and E" },
        .{ "Run", "right click or Shift" },
        .{ "Jump", "Space, twice in the air" },
        .{ "Swing", "click, J or F" },
        .{ "Map", "Tab" },
        .{ "Sound", "M, Left and Right" },
        .{ "Pause", "P or Escape" },
    };
    const rows: []const [2][]const u8 = if (p.g.touch) &touch_rows else &key_rows;
    const tall = 28 * s + @as(f32, @floatFromInt(rows.len)) * 20 * s;
    const x = p.w / 2 - 210 * s;
    try p.box(x, y0, 420 * s, tall, ink, 0.45, 14 * s);
    try p.words("Keys", p.w / 2, y0 + 6 * s, 18, gold, 1, .center);
    for (rows, 0..) |row, i| {
        const y = y0 + 28 * s + @as(f32, @floatFromInt(i)) * 20 * s;
        try p.words(row[0], x + 18 * s, y, 16, gold, 1, .left);
        try p.words(row[1], x + 120 * s, y, 16, cream, 1, .left);
    }
}

fn mission(p: Pen, t: *const cities.Theme) !void {
    const g = p.g;
    const s = p.s;
    const x = 16 * s;
    const rows: f32 = 3 + @as(f32, @floatFromInt(@intFromBool(t.visit_church))) + @as(f32, @floatFromInt(@intFromBool(t.shovel)));
    const tall = 28 * s + rows * 24 * s;
    var y = p.h - tall - 16 * s;
    try p.box(x, y, 268 * s, tall, ink, 0.45, 16 * s);
    var buffer: [64]u8 = undefined;
    const level = try std.fmt.bufPrint(&buffer, "Level {d}  {s}", .{ g.city_index + 1, t.name });
    try p.words(level, x + 14 * s, y + 8 * s, 18, gold, 1, .left);
    y += 32 * s;
    if (t.shovel) {
        try p.words(if (g.shovel_found) "OK  Find the mayor's shovel" else "--  Find the mayor's shovel", x + 14 * s, y, 18, if (g.shovel_found) gold else cream, 1, .left);
        y += 24 * s;
    }
    const coins = try std.fmt.bufPrint(&buffer, "{s}  {d} / {d} coins", .{ if (g.purse >= t.goal) "OK" else "--", g.purse, t.goal });
    try p.words(coins, x + 14 * s, y, 18, if (g.purse >= t.goal) gold else cream, 1, .left);
    y += 24 * s;
    try p.words(if (g.bull_beaten) "OK  Beat the bull" else "--  Beat the bull", x + 14 * s, y, 18, if (g.bull_beaten) gold else cream, 1, .left);
    if (t.visit_church) {
        y += 24 * s;
        try p.words(if (g.church_visited) "OK  Visit the church" else "--  Visit the church", x + 14 * s, y, 18, if (g.church_visited) gold else cream, 1, .left);
    }
}

fn radar(p: Pen, full: bool) !void {
    const g = p.g;
    const s = p.s;
    const map = g.theme().map;
    const cols: f32 = @floatFromInt(map[0].len);
    const rows: f32 = @floatFromInt(map.len);
    const size = if (full) @min(p.w, p.h) * 0.72 else 168 * s;
    const x = if (full) (p.w - size) / 2 else p.w - size - 16 * s;
    const y = if (full) (p.h - size) / 2 else 80 * s;
    if (full) try p.box(0, 0, p.w, p.h, ink, 0.55, 0);
    try p.box(x - 6 * s, y - 6 * s, size + 12 * s, size + 12 * s, ink, 0.72, 12 * s);
    const cw = size / cols;
    const ch = size / rows;
    for (map, 0..) |row, zi| for (row, 0..) |c, xi| {
        const color = cellColor(c);
        try p.box(x + @as(f32, @floatFromInt(xi)) * cw, y + @as(f32, @floatFromInt(zi)) * ch, cw + 0.4, ch + 0.4, color, 1, 0);
    };
    for (g.coins.items) |coin| if (!coin.taken) try mark(p, x, y, size, coin.position, gold, if (full) 3.2 * s else 2.1 * s);
    if (!g.shovel_found) try mark(p, x, y, size, g.city.shovel, hex(0xd8e8f4), if (full) 5 * s else 3.4 * s);
    try mark(p, x, y, size, g.city.mayor, hex(0xc9a227), if (full) 5 * s else 3.2 * s);
    if (g.theme().visit_church) try mark(p, x, y, size, g.city.church_at, hex(0xf2e6cc), if (full) 5 * s else 3.2 * s);
    try mark(p, x, y, size, g.city.arch, if (g.arch_open) gold else hex(0x8a6a28), if (full) 5.5 * s else 3.6 * s);
    for (g.foes.items) |f| if (f.kind == .bull) try mark(p, x, y, size, f.position, hex(0xd0102a), if (full) 5 * s else 3.2 * s);
    const feet = g.player.body.feet();
    try mark(p, x, y, size, feet, cream, if (full) 5.5 * s else 3.8 * s);
    const ahead = feet.add(.init(-@sin(g.player.facing) * 3.2, 0, -@cos(g.player.facing) * 3.2));
    try mark(p, x, y, size, ahead, gold, if (full) 3 * s else 2.2 * s);
    if (full) {
        try p.words(g.theme().name, p.w / 2, y - 36 * s, 28, gold, 1, .center);
        try p.words(if (g.touch) "Tap the map to close" else "Tab closes the map    gold dots are coins", p.w / 2, y + size + 16 * s, 20, cream, 1, .center);
    } else try p.words(if (g.touch) "Map" else "Tab", x + size / 2, y + size + 4 * s, 14, cream, 0.85, .center);
}

fn cellColor(c: u8) zenity.Vec3 {
    return switch (c) {
        '#', 'S' => hex(0x3a2a28),
        'H' => hex(0x5a4038),
        'C', 'c' => hex(0x8a7048),
        'P', 'K', 'F', 'A' => hex(0x6a5a38),
        else => hex(0x2a3a32),
    };
}

fn mark(p: Pen, x: f32, y: f32, size: f32, at: zenity.Vec3, color: zenity.Vec3, r: f32) !void {
    const g = p.g;
    const u = (at.x + g.city.half[0]) / (g.city.half[0] * 2);
    const v = (at.z + g.city.half[1]) / (g.city.half[1] * 2);
    try p.circle(x + u * size, y + v * size, r, color, 1);
}

/// True when a tap lands on the small map, so fingers can open it.
pub fn radarAt(w: f32, h: f32, scale: f32, at: [2]f32) bool {
    const s = pauseScale(w, h, scale);
    const size = 168 * s;
    const x = w - size - 16 * s;
    const y = 80 * s;
    return at[0] >= x and at[0] <= x + size and at[1] >= y and at[1] <= y + size;
}

/// A dot at the edge of the screen in the direction of the arch, when it is out of view.
fn pointer(p: Pen) !void {
    const c = p.g.camera;
    const forward = c.target.sub(c.position).normalize();
    const right = forward.cross(.init(0, 1, 0)).normalize();
    const d = p.g.city.arch.sub(c.position);
    const x = d.dot(right);
    const z = d.dot(forward);
    if (z > 0 and @abs(x) < z * 0.7) return;
    const side: f32 = if (x > 0) 1 else -1;
    const at = p.w / 2 + side * (p.w / 2 - 40 * p.s);
    const swing = side * 6 * p.s * @sin(p.g.time * 6);
    for (0..3) |i| {
        const n: f32 = @floatFromInt(i);
        try p.circle(at + swing - side * n * 16 * p.s, p.h / 2, (11 - 3 * n) * p.s, gold, 1 - 0.25 * n);
    }
}
