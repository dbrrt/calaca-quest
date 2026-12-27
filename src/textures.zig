//! Every texture of the game, painted in code. Most are nearly white, and tinted by what they cover.

const std = @import("std");
const zenity = @import("zenity");
const Allocator = std.mem.Allocator;
const Texture = zenity.Texture;

const size = 256;

pub const Name = enum { plaster, cobble, paver, roof, wood, stone, talavera, papel, heart, bone, cloth, leather, felt, bone_n, cloth_n, leather_n, felt_n };

fn isNormal(name: Name) bool {
    return switch (name) {
        .bone_n, .cloth_n, .leather_n, .felt_n => true,
        else => false,
    };
}

pub const Set = std.EnumArray(Name, Texture);

pub fn make(gpa: Allocator) !Set {
    var out: Set = .initUndefined();
    const pixels = try gpa.alloc([4]u8, size * size);
    defer gpa.free(pixels);
    inline for (comptime std.enums.values(Name)) |name| {
        for (pixels, 0..) |*p, i| {
            const u = (@as(f32, @floatFromInt(i % size)) + 0.5) / size;
            const v = (@as(f32, @floatFromInt(i / size)) + 0.5) / size;
            const c: [4]f32 = switch (name) {
                .bone_n, .cloth_n, .leather_n, .felt_n => normalOf(name, u, v),
                else => @field(@This(), @tagName(name))(u, v),
            };
            for (p, c) |*to, from| to.* = @intFromFloat(@round(std.math.clamp(from, 0, 1) * 255));
        }
        var plain: Texture = .{ .width = size, .height = size, .pixels = pixels };
        if (isNormal(name)) plain.encoding = .linear;
        out.set(name, try plain.withMipmaps(gpa));
    }
    return out;
}

fn hash(x: i32, y: i32, seed: u32) f32 {
    var h: u32 = @bitCast(x *% 374761393 +% y *% 668265263);
    h = (h ^ seed *% 1274126177) *% 1103515245;
    h ^= h >> 15;
    h *%= 2246822519;
    h ^= h >> 13;
    return @as(f32, @floatFromInt(h & 0xffff)) / 0xffff;
}

/// Smooth random values that repeat after `period`.
fn noise(x: f32, y: f32, period: i32, seed: u32) f32 {
    const cx: i32 = @intFromFloat(@floor(x));
    const cy: i32 = @intFromFloat(@floor(y));
    const fx = x - @floor(x);
    const fy = y - @floor(y);
    const sx = fx * fx * (3 - 2 * fx);
    const sy = fy * fy * (3 - 2 * fy);
    const at = struct {
        fn at(a: i32, b: i32, p: i32, s: u32) f32 {
            return hash(@mod(a, p), @mod(b, p), s);
        }
    }.at;
    const top = std.math.lerp(at(cx, cy, period, seed), at(cx + 1, cy, period, seed), sx);
    const low = std.math.lerp(at(cx, cy + 1, period, seed), at(cx + 1, cy + 1, period, seed), sx);
    return std.math.lerp(top, low, sy);
}

fn clouds(u: f32, v: f32, seed: u32) f32 {
    var sum: f32 = 0;
    var weight: f32 = 0.5;
    var n: i32 = 4;
    for (0..5) |_| {
        const f: f32 = @floatFromInt(n);
        sum += weight * noise(u * f, v * f, n, seed);
        weight /= 2;
        n *= 2;
    }
    return sum;
}

fn grey(v: f32) [4]f32 {
    return .{ v, v, v, 1 };
}

fn step(from: f32, to: f32, x: f32) f32 {
    const t = std.math.clamp((x - from) / (to - from), 0, 1);
    return t * t * (3 - 2 * t);
}

fn plaster(u: f32, v: f32) [4]f32 {
    return grey(0.84 + 0.12 * clouds(u, v, 1) + 0.06 * noise(u * 64, v * 64, 64, 2));
}

/// Round stones in a jittered grid, dark in between.
fn cobble(u: f32, v: f32) [4]f32 {
    const n = 9;
    const x = u * n;
    const y = v * n;
    var nearest: f32 = 9;
    var second: f32 = 9;
    var shade: f32 = 0;
    var j: i32 = -1;
    while (j <= 1) : (j += 1) {
        var i: i32 = -1;
        while (i <= 1) : (i += 1) {
            const cx = @as(i32, @intFromFloat(@floor(x))) + i;
            const cy = @as(i32, @intFromFloat(@floor(y))) + j;
            const wx = @mod(cx, n);
            const wy = @mod(cy, n);
            const px = @as(f32, @floatFromInt(cx)) + 0.5 + 0.6 * (hash(wx, wy, 5) - 0.5);
            const py = @as(f32, @floatFromInt(cy)) + 0.5 + 0.6 * (hash(wx, wy, 6) - 0.5);
            const d = std.math.hypot(px - x, py - y);
            if (d < nearest) {
                second = nearest;
                nearest = d;
                shade = hash(wx, wy, 7);
            } else second = @min(second, d);
        }
    }
    const inside = step(0.03, 0.22, second - nearest);
    return grey((0.42 + 0.58 * inside) * (0.72 + 0.28 * shade) + 0.06 * (clouds(u, v, 8) - 0.5));
}

fn paver(u: f32, v: f32) [4]f32 {
    const n = 4;
    const x = u * n;
    const y = v * n;
    const edge = @min(@min(x - @floor(x), 1 - (x - @floor(x))), @min(y - @floor(y), 1 - (y - @floor(y))));
    const shade = hash(@intFromFloat(x), @intFromFloat(y), 11);
    const dark: f32 = if ((@as(u32, @intFromFloat(x)) + @as(u32, @intFromFloat(y))) % 2 == 0) 0.1 else 0;
    return grey((0.6 + 0.4 * step(0.01, 0.045, edge)) * (0.86 + 0.14 * shade - dark) - 0.08 * clouds(u, v, 12));
}

/// Rows of half round clay tiles.
fn roof(u: f32, v: f32) [4]f32 {
    const x = u * 8 - @floor(u * 8);
    const y = v * 5 - @floor(v * 5);
    const shade = hash(@intFromFloat(u * 8), @intFromFloat(v * 5), 21);
    return grey((0.45 + 0.55 * @sin(x * std.math.pi)) * (0.7 + 0.3 * step(0, 0.25, y)) * (0.8 + 0.2 * shade));
}

fn wood(u: f32, v: f32) [4]f32 {
    const x = u * 5;
    const plank: i32 = @intFromFloat(x);
    const edge = @min(x - @floor(x), 1 - (x - @floor(x)));
    const grain = noise(u * 64, v * 4 + @as(f32, @floatFromInt(plank)) * 1.7, 64, 31);
    return grey((0.5 + 0.5 * step(0.01, 0.05, edge)) * (0.75 + 0.1 * hash(plank, 0, 32) + 0.2 * grain));
}

fn stone(u: f32, v: f32) [4]f32 {
    const rows = 6;
    const y = v * rows;
    const row: i32 = @intFromFloat(y);
    const x = @mod(u * 3 + 0.5 * @as(f32, @floatFromInt(@mod(row, 2))), 3);
    const fx = x - @floor(x);
    const fy = y - @floor(y);
    const edge = @min(@min(fx, 1 - fx) * 2, @min(fy, 1 - fy));
    return grey((0.62 + 0.38 * step(0.01, 0.09, edge)) * (0.82 + 0.18 * hash(@intFromFloat(x), row, 41)) - 0.14 * clouds(u, v, 42));
}

/// Four painted tiles, each with a flower.
fn talavera(u: f32, v: f32) [4]f32 {
    const x = (u * 2 - @floor(u * 2)) - 0.5;
    const y = (v * 2 - @floor(v * 2)) - 0.5;
    const r = std.math.hypot(x, y);
    const a = std.math.atan2(y, x);
    const white: [4]f32 = .{ 0.93, 0.9, 0.83, 1 };
    const blue: [4]f32 = .{ 0.1, 0.25, 0.6, 1 };
    const gold: [4]f32 = .{ 0.93, 0.62, 0.12, 1 };
    const clay: [4]f32 = .{ 0.72, 0.3, 0.2, 1 };
    if (@max(@abs(x), @abs(y)) > 0.487) return .{ 0.55, 0.5, 0.45, 1 };
    if (r < 0.07) return gold;
    if (r < 0.12 + 0.13 * @abs(@cos(2 * a))) return blue;
    if (@abs(r - 0.33) < 0.018) return gold;
    const corner = std.math.hypot(@abs(x) - 0.5, @abs(y) - 0.5);
    if (corner < 0.1) return clay;
    if (corner < 0.18) return blue;
    return white;
}

/// Tissue paper with a pattern cut out of it. The holes are transparent.
fn papel(u: f32, v: f32) [4]f32 {
    const hole: [4]f32 = .{ 1, 1, 1, 0 };
    const x = @abs(u - 0.5);
    // A fringe of round tongues.
    if (v > 0.86) {
        const t = u * 6 - @floor(u * 6) - 0.5;
        if (v - 0.86 > 0.14 * @sqrt(@max(0, 1 - 4 * t * t))) return hole;
    }
    // A skull in the middle.
    const y = v - 0.42;
    const skull = std.math.hypot(x / 1.0, y / 0.95) < 0.2 or (x < 0.11 and y > 0.1 and y < 0.27);
    if (skull) {
        const eye = std.math.hypot(x - 0.085, y - 0.01) < 0.05;
        const nose = x < 0.02 and y > 0.07 and y < 0.11;
        const teeth = y > 0.17 and y < 0.24 and @mod(x + 0.01, 0.045) < 0.014;
        return if (eye or nose or teeth) hole else .{ 1, 1, 1, 1 };
    }
    // A ring of petals around it, and small holes along the edges.
    const r = std.math.hypot(x, y);
    const a = std.math.atan2(y, u - 0.5);
    if (r > 0.27 and r < 0.35 and @cos(a * 12) > 0.1) return hole;
    if (x > 0.41 and x < 0.45 and @mod(v, 0.1) < 0.055 and v < 0.84) return hole;
    if (v > 0.03 and v < 0.07 and @mod(u, 0.1) < 0.055) return hole;
    return .{ 1, 1, 1, 1 };
}

fn heightOf(name: Name, u: f32, v: f32) f32 {
    return switch (name) {
        .bone_n => bone(u, v)[0],
        .cloth_n => cloth(u, v)[0],
        .leather_n => leather(u, v)[0],
        .felt_n => felt(u, v)[0],
        else => 0.5,
    };
}

fn normalOf(name: Name, u: f32, v: f32) [4]f32 {
    const e = 1.0 / @as(f32, size);
    const dx = heightOf(name, u + e, v) - heightOf(name, u - e, v);
    const dy = heightOf(name, u, v + e) - heightOf(name, u, v - e);
    const n = .{ -dx * 6, -dy * 6, 1 };
    const len = @sqrt(n[0] * n[0] + n[1] * n[1] + n[2] * n[2]);
    return .{ n[0] / len * 0.5 + 0.5, n[1] / len * 0.5 + 0.5, n[2] / len * 0.5 + 0.5, 1 };
}

/// Ivory with pores, hairline cracks, and a warm stain in the hollows.
fn bone(u: f32, v: f32) [4]f32 {
    const pores = clouds(u * 1.4, v * 1.4, 51);
    const crack = @abs(noise(u * 18, v * 18, 18, 52) - 0.5);
    const line = step(0.02, 0.0, crack);
    const shade = 0.7 + 0.28 * pores - 0.32 * line - 0.12 * noise(u * 48, v * 48, 48, 53);
    return .{ shade, shade * 0.95, shade * 0.82, 1 };
}

/// Woven cloth with a diamond embroidery, for dresses, ponchos and bows.
fn cloth(u: f32, v: f32) [4]f32 {
    const weave = 0.5 + 0.5 * @sin(u * std.math.tau * 28) * @sin(v * std.math.tau * 28);
    const x = u * 6 - @floor(u * 6) - 0.5;
    const y = v * 6 - @floor(v * 6) - 0.5;
    const diamond = step(0.22, 0.08, @abs(x) + @abs(y));
    const stitch = step(0.04, 0.0, @abs(@abs(x) + @abs(y) - 0.28));
    const shade = 0.58 + 0.28 * weave + 0.22 * diamond + 0.16 * stitch;
    return .{ shade, shade * 0.9, shade * 0.84, 1 };
}

/// Boot leather with grain and scuffs.
fn leather(u: f32, v: f32) [4]f32 {
    const grain = clouds(u * 2.2, v * 0.7, 61);
    const crease = @abs(@sin((v * 9 + noise(u * 8, v * 3, 8, 62)) * std.math.pi));
    const shade = 0.42 + 0.4 * grain + 0.18 * crease;
    return .{ shade, shade * 0.74, shade * 0.52, 1 };
}

/// Hat felt, soft and a little mottled.
fn felt(u: f32, v: f32) [4]f32 {
    const nap = clouds(u * 3, v * 3, 71);
    const shade = 0.5 + 0.38 * nap + 0.12 * noise(u * 40, v * 40, 40, 72);
    return .{ shade, shade * 0.92, shade * 0.86, 1 };
}

fn heart(u: f32, v: f32) [4]f32 {
    const x = (u - 0.5) * 2.5;
    const y = (0.55 - v) * 2.5;
    const k = x * x + y * y - 1;
    return .{ 1, 1, 1, 0.5 - 14 * (k * k * k - x * x * y * y * y) };
}
