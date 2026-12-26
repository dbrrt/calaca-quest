//! What lies over the picture: coins, hearts, words and buttons for fingers.

const std = @import("std");
const zenity = @import("zenity");
const geo = @import("geo.zig");
const Game = @import("Game.zig");
const cities = @import("cities.zig");
const hex = geo.hex;
const Rect = zenity.Rect;

const cream = hex(0xfff4dc);
const gold = hex(0xffc132);
const pink = hex(0xf0288f);
const ink = hex(0x1b0f1e);

/// Where the buttons for fingers are, in points from the bottom right, and how large.
pub const jump_button = [3]f32{ 84, 96, 46 };
pub const strike_button = [3]f32{ 186, 70, 40 };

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
            try p.words("Three Mexican cities, one restless skeleton, a pile of coins", middle, y + 104 * s, 24, cream, 1, .center);
            const blink = 0.65 + 0.35 * @sin(g.time * 4);
            try p.words(if (g.touch) "Tap to play" else "Click or press Enter to play", middle, h - 128 * s, 36, cream, blink, .center);
            if (!g.touch) try p.words("WASD move   Shift run   Space jump, twice for more   Click or J swing   M sound   P pause", middle, h - 62 * s, 19, cream, 0.9, .center);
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
    var buffer: [128]u8 = undefined;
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
        const line = try std.fmt.bufPrint(&buffer, "Find {d} coins to open the marigold arch. Lanterns mark open houses.", .{t.goal});
        try p.words(line, middle, h * 0.2, 25, cream, o, .center);
    }
    if (enough and g.phase == .playing) {
        try p.words("The arch is open! Follow the light", middle, 26 * s, 28, gold, 0.8 + 0.2 * @sin(g.time * 5), .center);
        try pointer(p);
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
        try p.words("Paused", middle, h * 0.32, 72, gold, 1, .center);
        try p.words(if (g.touch) "Tap to go on" else "Click or press Enter to go on", middle, h * 0.32 + 92 * s, 30, cream, 1, .center);
    }
    // Black while cities change.
    const dark = if (g.phase == .leaving) @min(1, g.phase_time) else @max(0, 1 - age * 1.6);
    if (dark > 0 and (g.phase == .leaving or g.city_index > 0)) try p.box(0, 0, w, h, .zero, dark, 0);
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
