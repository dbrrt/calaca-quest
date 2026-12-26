//! What the enemies look like: piñatas in strips of paper, and a cactus with a temper.

const std = @import("std");
const zenity = @import("zenity");
const geo = @import("geo.zig");
const Allocator = std.mem.Allocator;
const Vec3 = zenity.Vec3;
const Mesh = zenity.Mesh;
const Frame = geo.Frame;
const Builder = geo.Builder;
const hex = geo.hex;
const shapes = zenity.shapes;

/// Bodies face -Z. Legs and heads hang from the origin, so that they can swing.
pub const Part = enum { burro_body, burro_head, burro_leg, bull_body, bull_head, bull_leg, nopal, tuna };
pub const Meshes = std.EnumArray(Part, Mesh);

const paper = [_]Vec3{ hex(0xe0218a), hex(0xf5c518), hex(0x14a5c4), hex(0xf2711c), hex(0x5cb531), hex(0x7a35b0) };
const night = [_]Vec3{ hex(0x5a0f1c), hex(0x8f1626), hex(0x5a0f1c), hex(0xd98a1a) };

pub fn build(gpa: Allocator) !Meshes {
    var out: Meshes = .initUndefined();
    out.set(.burro_body, try body(gpa, &paper, .init(0.24, 0.24, 0.42), 9));
    out.set(.bull_body, try body(gpa, &night, .init(0.62, 0.62, 0.95), 13));
    out.set(.burro_leg, try leg(gpa, &paper, 0.085, 0.42));
    out.set(.bull_leg, try leg(gpa, &night, 0.17, 0.62));
    out.set(.burro_head, try burroHead(gpa));
    out.set(.bull_head, try bullHead(gpa));
    out.set(.nopal, try nopal(gpa));
    out.set(.tuna, try tuna(gpa));
    return out;
}

fn ball(b: *Builder, f: Frame, p: Vec3, scale: Vec3, color: Vec3) !void {
    try b.take(f, try shapes.sphere(b.gpa, .{ .radius = 1, .segments = 14, .rings = 9 }), p, scale, color);
}

/// A strip of paper with a cut edge, around a box.
fn fringe(b: *Builder, f: Frame, center: Vec3, half: Vec3, color: Vec3) !void {
    try b.box(f, center, half, color);
    const n = 6;
    for (0..n) |i| {
        const t = (@as(f32, @floatFromInt(i)) + 0.5) / n * 2 - 1;
        const shade = color.scale(if (i % 2 == 0) 0.75 else 1);
        const z = center.z + half.z;
        for ([_]f32{ -1, 1 }) |s| {
            try b.box(f, .init(center.x + s * half.x, center.y + t * half.y, z), .init(0.012, half.y / n * 0.85, 0.035), shade);
            try b.box(f, .init(center.x + t * half.x, center.y + s * half.y, z), .init(half.x / n * 0.85, 0.012, 0.035), shade);
        }
    }
}

fn body(gpa: Allocator, colors: []const Vec3, half: Vec3, strips: usize) !Mesh {
    var b: Builder = .{ .gpa = gpa };
    const deep = half.z / @as(f32, @floatFromInt(strips));
    for (0..strips) |i| {
        const z = -half.z + deep * (2 * @as(f32, @floatFromInt(i)) + 1);
        const swell = 1 - 0.12 * std.math.pow(f32, @abs(z / half.z), 3);
        try fringe(&b, .{}, .init(0, 0, z), .init(half.x * swell, half.y * swell, deep), colors[i % colors.len]);
    }
    // A tail of ribbons.
    for (0..5) |i| {
        const s = (@as(f32, @floatFromInt(i)) - 2) * 0.12;
        const f = (Frame{ .p = .init(0, half.y * 0.7, half.z) }).turned(geo.rotX(-0.5)).turned(geo.rotZ(s));
        try b.box(f, .init(0, -half.y * 0.75, 0.05), .init(half.x * 0.07, half.y * 0.75, 0.01), colors[i % colors.len]);
    }
    return b.finish();
}

fn leg(gpa: Allocator, colors: []const Vec3, wide: f32, long: f32) !Mesh {
    var b: Builder = .{ .gpa = gpa };
    for (0..4) |i| {
        const h = long / 8;
        try b.box(.{}, .init(0, -h * (2 * @as(f32, @floatFromInt(i)) + 1), 0), .init(wide * (1 - 0.05 * @as(f32, @floatFromInt(i % 2))), h, wide), colors[(i + 1) % colors.len]);
    }
    return b.finish();
}

fn angryEyes(b: *Builder, f: Frame, x: f32, y: f32, z: f32, r: f32) !void {
    for ([_]f32{ -1, 1 }) |s| {
        try ball(b, f, .init(s * x, y, z), .init(r, r, r * 0.5), .one);
        try ball(b, f, .init(s * x * 0.9, y - r * 0.15, z - r * 0.4), .init(r * 0.45, r * 0.45, r * 0.25), hex(0x100808));
        const brow = f.at(.init(s * x, y + r * 0.8, z - r * 0.35)).turned(geo.rotZ(s * 0.45));
        try b.box(brow, .zero, .init(r * 1.15, r * 0.22, r * 0.2), hex(0x100808));
    }
}

/// The neck starts at the origin.
fn burroHead(gpa: Allocator) !Mesh {
    var b: Builder = .{ .gpa = gpa };
    const neck: Frame = .{ .q = geo.rotX(-0.45) };
    for (0..4) |i| try fringe(&b, neck.turned(geo.rotX(std.math.pi / 2.0)), .init(0, 0, -0.06 - 0.11 * @as(f32, @floatFromInt(i))), .init(0.12, 0.13, 0.055), paper[(i + 2) % paper.len]);
    const f: Frame = .{ .p = .init(0, 0.46, -0.24), .q = geo.rotX(-0.25) };
    for (0..4) |i| {
        const n: f32 = @floatFromInt(i);
        try fringe(&b, f, .init(0, -0.01 * (3 - n), -0.27 + 0.13 * n), .init(0.1 + 0.018 * n, 0.1 + 0.018 * n, 0.065), paper[(i * 2 + 1) % paper.len]);
    }
    try b.box(f, .init(0, -0.02, -0.345), .init(0.09, 0.08, 0.015), hex(0xf5ead0));
    for ([_]f32{ -1, 1 }) |s| {
        try b.box(f, .init(s * 0.04, 0, -0.362), .init(0.015, 0.02, 0.005), hex(0x100808));
        const ear = f.at(.init(s * 0.09, 0.14, 0.13)).turned(geo.rotZ(-s * 0.25));
        try b.box(ear, .init(0, 0.15, 0), .init(0.045, 0.16, 0.025), paper[0]);
        try b.box(ear, .init(0, 0.14, -0.022), .init(0.024, 0.11, 0.008), paper[1]);
    }
    try angryEyes(&b, f, 0.085, 0.1, -0.14, 0.055);
    return b.finish();
}

fn bullHead(gpa: Allocator) !Mesh {
    var b: Builder = .{ .gpa = gpa };
    for (0..4) |i| {
        const n: f32 = @floatFromInt(i);
        try fringe(&b, .{}, .init(0, -0.03 * (3 - n), -0.6 + 0.17 * n), .init(0.2 + 0.05 * n, 0.22 + 0.04 * n, 0.085), night[i % night.len]);
    }
    try b.box(.{}, .init(0, -0.1, -0.7), .init(0.19, 0.15, 0.02), hex(0xd9a26a));
    const ring: Frame = .{ .p = .init(0, -0.2, -0.73), .q = geo.rotX(std.math.pi / 2.0) };
    try b.take(ring, try shapes.torus(gpa, .{ .radius = 0.09, .tube_radius = 0.018, .segments = 18, .tube_segments = 7 }), .zero, .one, hex(0xf0b429));
    for ([_]f32{ -1, 1 }) |s| {
        try b.box(.{}, .init(s * 0.08, -0.08, -0.725), .init(0.03, 0.03, 0.005), hex(0x100808));
        const horn = [_]Vec3{ .init(s * 0.28, 0.2, -0.1), .init(s * 0.55, 0.26, -0.14), .init(s * 0.72, 0.42, -0.28), .init(s * 0.72, 0.6, -0.45) };
        try b.take(.{}, try shapes.tube(gpa, &horn, .{ .radii = &.{ 0.1, 0.09, 0.06, 0.015 }, .segments = 10 }), .zero, .one, hex(0xf5ead0));
        try ball(&b, .{}, .init(s * 0.2, 0.12, -0.42), .init(0.09, 0.09, 0.05), hex(0xffe08a));
        try ball(&b, .{}, .init(s * 0.18, 0.1, -0.46), .init(0.04, 0.045, 0.025), hex(0xb00010));
        try b.box((Frame{ .p = .init(s * 0.2, 0.21, -0.44) }).turned(geo.rotZ(s * 0.45)), .zero, .init(0.12, 0.028, 0.04), hex(0x100808));
    }
    // A flower between the horns.
    for (0..7) |i| {
        const a = std.math.tau * @as(f32, @floatFromInt(i)) / 7;
        try ball(&b, .{}, .init(0.09 * @cos(a), 0.3, -0.2 + 0.09 * @sin(a)), .splat(0.07), hex(0xff8a00));
    }
    return b.finish();
}

fn nopal(gpa: Allocator) !Mesh {
    var b: Builder = .{ .gpa = gpa };
    const pads = [_]struct { p: Vec3, s: Vec3, turn: f32 }{
        .{ .p = .init(0, 0.75, 0), .s = .init(0.5, 0.75, 0.22), .turn = 0 },
        .{ .p = .init(-0.52, 1.45, 0), .s = .init(0.27, 0.4, 0.13), .turn = 0.55 },
        .{ .p = .init(0.5, 1.5, 0.02), .s = .init(0.3, 0.42, 0.14), .turn = -0.45 },
        .{ .p = .init(0.03, 1.78, 0), .s = .init(0.27, 0.38, 0.13), .turn = 0.05 },
    };
    for (pads, 0..) |pad, k| {
        const f: Frame = .{ .p = pad.p, .q = geo.rotZ(pad.turn) };
        try ball(&b, f, .zero, pad.s, if (k % 2 == 0) hex(0x4d8f3a) else hex(0x64a844));
        for (0..14) |i| {
            const a = @as(f32, @floatFromInt(i)) * 2.4;
            const r = 0.9 * @sqrt((@as(f32, @floatFromInt(i)) + 0.5) / 14);
            const x = r * @cos(a);
            const y = r * @sin(a);
            const z = @sqrt(@max(0, 1 - r * r));
            for ([_]f32{ -1, 1 }) |s| {
                // Leaves room for the face.
                if (k == 0 and s < 0 and @abs(x) < 0.75 and y > -0.25 and y < 0.6) continue;
                try b.box(f, .init(x * pad.s.x, y * pad.s.y, s * (z * pad.s.z + 0.03)), .init(0.006, 0.006, 0.045), hex(0xf5ead0));
            }
        }
        if (k > 0) {
            const top = f.at(.init(0, pad.s.y, 0));
            try ball(&b, top, .init(0, 0.05, 0), .init(0.06, 0.09, 0.06), hex(0xc2185b));
            try ball(&b, top, .init(0, 0.14, 0), .init(0.08, 0.03, 0.08), hex(0xf5c518));
        }
    }
    for ([_]f32{ -1, 1 }) |s| {
        try ball(&b, .{}, .init(s * 0.17, 0.95, -0.2), .init(0.105, 0.115, 0.05), .one);
        try ball(&b, .{}, .init(s * 0.15, 0.94, -0.24), .init(0.045, 0.055, 0.025), hex(0x100808));
        try b.box((Frame{ .p = .init(s * 0.17, 1.07, -0.23) }).turned(geo.rotZ(s * 0.4)), .zero, .init(0.13, 0.028, 0.03), hex(0x173010));
    }
    try b.box(.{}, .init(0, 0.68, -0.21), .init(0.17, 0.06, 0.025), hex(0x100808));
    for (0..4) |i| try b.box(.{}, .init(-0.12 + 0.08 * @as(f32, @floatFromInt(i)), 0.7, -0.225), .init(0.026, 0.028, 0.02), .one);
    // The moustache.
    for ([_]f32{ -1, 1 }) |s| try ball(&b, .{ .q = geo.rotZ(-s * 0.2) }, .init(s * 0.12, 0.79, -0.235), .init(0.13, 0.04, 0.03), hex(0x1a0f0a));
    return b.finish();
}

/// A prickly pear, which it throws.
fn tuna(gpa: Allocator) !Mesh {
    var b: Builder = .{ .gpa = gpa };
    try ball(&b, .{}, .zero, .init(0.14, 0.18, 0.14), hex(0xc2185b));
    for (0..16) |i| {
        const a = @as(f32, @floatFromInt(i)) * 2.4;
        const y = -0.9 + 1.8 * @as(f32, @floatFromInt(i)) / 15;
        const r = @sqrt(1 - y * y);
        const f: Frame = .{ .q = .lookRotation(.init(r * @cos(a), y, r * @sin(a)), .init(0.1, 1, 0)) };
        try b.box(f, .init(0, 0, -0.19), .init(0.007, 0.007, 0.05), hex(0xf5ead0));
    }
    return b.finish();
}
