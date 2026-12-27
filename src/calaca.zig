//! The hero: a skeleton of stiff bones, moved by a few angles.

const std = @import("std");
const zenity = @import("zenity");
const geo = @import("geo.zig");
const Allocator = std.mem.Allocator;
const Vec3 = zenity.Vec3;
const Mesh = zenity.Mesh;
const Frame = geo.Frame;
const Builder = geo.Builder;
const hex = geo.hex;
const rotX = geo.rotX;
const rotY = geo.rotY;
const rotZ = geo.rotZ;
const shapes = zenity.shapes;
const sdf = zenity.sdf;

const bone = hex(0xf4ead2);
const dark = hex(0x120c10);
const gold = hex(0xe0a526);

pub const Part = enum { skull, jaw, eyes, hat, chest, pelvis, upper_arm, forearm, hand, thigh, shin, foot, guitar, catrina_hat, dress, poncho, ranchero_hat, bow };

/// Who the player, or a townsfolk, is dressed as.
pub const Kind = enum { charro, catrina, ranchero, nina };

pub const Look = struct {
    name: []const u8,
    blurb: []const u8,
    walk: f32,
    run: f32,
    tint: Vec3,
};

pub fn look(kind: Kind) Look {
    return switch (kind) {
        .charro => .{ .name = "Charro", .blurb = "Gold-trimmed hat, guitar on the back", .walk = 4.6, .run = 7.6, .tint = .one },
        .catrina => .{ .name = "Catrina", .blurb = "Flower hat and a long dress", .walk = 5.0, .run = 8.0, .tint = .init(1.02, 0.96, 1.04) },
        .ranchero => .{ .name = "Ranchero", .blurb = "Poncho and a smaller hat", .walk = 4.4, .run = 7.3, .tint = .init(1.04, 0.98, 0.92) },
        .nina => .{ .name = "Nina", .blurb = "A bow, and quick feet", .walk = 5.2, .run = 8.2, .tint = .init(1.05, 1.0, 0.98) },
    };
}
pub const Meshes = std.EnumArray(Part, Mesh);

const upper_arm = 0.27;
const forearm = 0.25;
const thigh = 0.4;
const shin = 0.4;
const hip_height = thigh + shin + 0.07;

/// Forward is -Z. Angles are in radians. Limbs swing forward and bodies lean back with positive ones.
pub const Pose = struct {
    lift: f32 = 0,
    turn: f32 = 0,
    lean: f32 = 0,
    sway: f32 = 0,
    chest: f32 = 0,
    twist: f32 = 0,
    nod: f32 = 0,
    look: f32 = 0,
    tilt: f32 = 0,
    jaw: f32 = 0,
    arm_l: f32 = 0,
    arm_r: f32 = 0,
    out_l: f32 = 0.12,
    out_r: f32 = 0.12,
    elbow_l: f32 = 0.25,
    elbow_r: f32 = 0.25,
    leg_l: f32 = 0,
    leg_r: f32 = 0,
    knee_l: f32 = 0,
    knee_r: f32 = 0,
    /// How far the guitar is from the back to the hand.
    armed: f32 = 0,

    pub fn mix(a: Pose, b: Pose, t: f32) Pose {
        var out: Pose = undefined;
        inline for (@typeInfo(Pose).@"struct".field_names) |name| @field(out, name) = std.math.lerp(@field(a, name), @field(b, name), t);
        return out;
    }
};

pub fn idle(time: f32) Pose {
    const breath = @sin(time * 2);
    return .{
        .lift = -0.012 + 0.006 * breath,
        .chest = 0.03 * breath,
        .look = 0.25 * @sin(time * 0.7),
        .tilt = 0.06 * @sin(time * 0.9),
        .arm_l = 0.06 * breath,
        .arm_r = -0.05 * breath,
        .out_l = 0.2,
        .out_r = 0.2,
        .leg_l = 0.05,
        .leg_r = -0.03,
        .knee_l = 0.08,
        .knee_r = 0.05,
    };
}

/// `phase` goes up by a full turn for two steps, and `effort` from 0 for a walk to 1 for a run.
pub fn stride(phase: f32, effort: f32) Pose {
    const s = @sin(phase);
    const c = @cos(phase);
    const swing = std.math.lerp(0.5, 0.95, effort);
    const bend = std.math.lerp(0.65, 1.5, effort);
    return .{
        .lift = -0.03 + std.math.lerp(0.025, 0.09, effort) * @abs(c),
        .lean = std.math.lerp(-0.05, -0.24, effort),
        .sway = 0.05 * s,
        .twist = 0.22 * s,
        .look = -0.15 * s,
        .nod = 0.12 * effort,
        .jaw = 0.12 * effort * @abs(s),
        .leg_l = swing * s + 0.1,
        .leg_r = -swing * s + 0.1,
        .knee_l = 0.12 + bend * @max(0, c),
        .knee_r = 0.12 + bend * @max(0, -c),
        .arm_l = -swing * s,
        .arm_r = swing * s,
        .elbow_l = std.math.lerp(0.4, 1.4, effort),
        .elbow_r = std.math.lerp(0.4, 1.4, effort),
    };
}

pub const rise: Pose = .{ .lean = -0.1, .chest = 0.12, .nod = 0.15, .arm_l = 2.5, .arm_r = 2.2, .out_l = 0.5, .out_r = 0.5, .leg_l = 0.9, .knee_l = 1.3, .leg_r = -0.25, .knee_r = 0.4, .jaw = 0.25 };

pub fn fall(time: f32) Pose {
    const flail = 0.3 * @sin(time * 18);
    return .{ .lean = 0.08, .nod = -0.2, .arm_l = 0.4 + flail, .arm_r = 0.4 - flail, .out_l = 1.7, .out_r = 1.7, .elbow_l = 0.5, .elbow_r = 0.5, .leg_l = 0.45, .knee_l = 0.7, .leg_r = -0.15, .knee_r = 0.6, .jaw = 0.4 };
}

/// The swing of the guitar, from right to left, with `t` from 0 to 1.
pub fn strike(t: f32) Pose {
    const k = if (t < 0.25) -t / 0.25 else -1 + 2 * @min(1, (t - 0.25) / 0.35);
    return .{ .lean = -0.12, .chest = -0.05, .twist = k * 1.35, .look = -k * 0.8, .arm_r = 1.5, .out_r = 0.35 - 0.3 * k, .elbow_r = 0.1, .arm_l = 0.9, .out_l = 0.7, .elbow_l = 1.1, .leg_l = 0.5, .knee_l = 0.35, .leg_r = -0.4, .knee_r = 0.15, .jaw = 0.35, .armed = 1 };
}

pub const hurt: Pose = .{ .lean = 0.35, .chest = 0.2, .nod = 0.3, .arm_l = 1.0, .arm_r = 1.2, .out_l = 1.2, .out_r = 1.2, .elbow_l = 0.8, .elbow_r = 0.8, .leg_l = 0.4, .knee_l = 0.2, .leg_r = -0.1, .knee_r = 0.5, .jaw = 0.6 };

pub fn dance(time: f32) Pose {
    const b = time * 6.2;
    const s = @sin(b);
    const q = @sin(b / 2);
    return .{
        .lift = -0.05 + 0.05 * @abs(s),
        .turn = 0.5 * @sin(b / 4),
        .sway = 0.16 * q,
        .twist = 0.3 * q,
        .nod = 0.12 * s,
        .tilt = -0.2 * q,
        .jaw = 0.2 + 0.2 * s,
        .arm_l = 2.3 + 0.4 * s,
        .arm_r = 1.2 - 0.3 * s,
        .out_l = 0.5,
        .out_r = 0.5,
        .elbow_l = 0.9,
        .elbow_r = 1.6,
        .leg_l = 0.35 * @max(0, q) + 0.1,
        .leg_r = 0.35 * @max(0, -q) + 0.1,
        .knee_l = 0.9 * @max(0, q) + 0.15,
        .knee_r = 0.9 * @max(0, -q) + 0.15,
    };
}

const Placed = struct { part: Part, frame: Frame, mirrored: bool = false };
pub const count = 19;

/// Where every bone is for a pose, with the feet at `root`.
pub fn place(root: Frame, p: Pose) [count]Placed {
    const hips = root.at(.init(0, hip_height + p.lift, 0)).turned(rotY(p.turn)).turned(rotZ(p.sway)).turned(rotX(p.lean));
    // Legs stay below the hips when the body leans.
    const stand = root.at(.init(0, hip_height + p.lift, 0)).turned(rotY(p.turn)).turned(rotZ(p.sway * 0.3));
    const chest = hips.at(.init(0, 0.1, 0)).turned(rotY(p.twist)).turned(rotX(p.chest));
    const head = chest.at(.init(0, 0.55, -0.01)).turned(rotY(p.look)).turned(rotX(p.nod)).turned(rotZ(p.tilt));
    var out: [count]Placed = undefined;
    out[0] = .{ .part = .pelvis, .frame = hips };
    out[1] = .{ .part = .chest, .frame = chest };
    out[2] = .{ .part = .skull, .frame = head };
    out[3] = .{ .part = .eyes, .frame = head };
    out[4] = .{ .part = .jaw, .frame = head.at(.init(0, 0.09, -0.02)).turned(rotX(-p.jaw)) };
    out[5] = .{ .part = .hat, .frame = head.at(.init(0, 0.34, 0.03)).turned(rotX(0.12)) };
    var n: usize = 6;
    var hand: Frame = undefined;
    for ([_]f32{ -1, 1 }) |s| {
        const left = s < 0;
        const shoulder = chest.at(.init(s * 0.2, 0.42, 0)).turned(rotX(if (left) p.arm_l else p.arm_r)).turned(rotZ(s * (if (left) p.out_l else p.out_r)));
        const elbow = shoulder.at(.init(0, -upper_arm, 0)).turned(rotX(if (left) p.elbow_l else p.elbow_r));
        hand = elbow.at(.init(0, -forearm, 0));
        const hip = stand.at(.init(s * 0.1, -0.03, 0)).turned(rotX(if (left) p.leg_l else p.leg_r));
        const knee = hip.at(.init(0, -thigh, 0)).turned(rotX(-(if (left) p.knee_l else p.knee_r)));
        const foot = knee.at(.init(0, -shin, 0)).turned(rotX(0.45 * (if (left) p.knee_l - p.leg_l else p.knee_r - p.leg_r)));
        for ([_]Placed{
            .{ .part = .upper_arm, .frame = shoulder },
            .{ .part = .forearm, .frame = elbow },
            .{ .part = .hand, .frame = hand, .mirrored = left },
            .{ .part = .thigh, .frame = hip },
            .{ .part = .shin, .frame = knee },
            .{ .part = .foot, .frame = foot },
        }) |b| {
            out[n] = b;
            n += 1;
        }
    }
    // On the back with the neck up, or in the right hand.
    const back = chest.at(.init(0.24, 0.78, 0.19)).turned(rotZ(-0.45));
    const held = hand.at(.init(0, -0.05, 0));
    out[n] = .{ .part = .guitar, .frame = .{ .p = back.p.lerp(held.p, p.armed), .q = back.q.slerp(held.q, p.armed) } };
    std.debug.assert(n + 1 == count);
    return out;
}

/// Bones that have lost their hold: `t` seconds after, they lie on the ground at height `floor`.
pub fn scatter(f: Frame, index: usize, t: f32, floor: f32) Frame {
    const n: f32 = @floatFromInt(index);
    const a = n * 2.4;
    const speed = 0.7 + 0.5 * @sin(n * 5.1);
    const low = floor + 0.07 + 0.03 * @sin(n * 3);
    const up = 2 + @sin(n * 1.7);
    const y = f.p.y + up * t - 9 * t * t;
    // When it lands.
    const landed = (up + @sqrt(up * up + 36 * @max(0, f.p.y - low))) / 18;
    const moving = @min(t, landed);
    return .{
        .p = .init(f.p.x + speed * @cos(a) * moving, @max(low, y), f.p.z + speed * @sin(a) * moving),
        .q = geo.rotY(a * moving).mul(rotX(5 * moving * @sin(n * 2.2))).mul(f.q),
    };
}

pub fn build(gpa: Allocator) !Meshes {
    var out: Meshes = .initUndefined();
    out.set(.skull, try skull(gpa));
    out.set(.jaw, try jaw(gpa));
    out.set(.eyes, try eyes(gpa));
    out.set(.hat, try hat(gpa));
    out.set(.chest, try chestMesh(gpa));
    out.set(.pelvis, try pelvis(gpa));
    out.set(.upper_arm, try limb(gpa, upper_arm, 0.034, false));
    out.set(.forearm, try limb(gpa, forearm, 0.028, true));
    out.set(.hand, try handMesh(gpa));
    out.set(.thigh, try limb(gpa, thigh, 0.042, false));
    out.set(.shin, try limb(gpa, shin, 0.036, true));
    out.set(.foot, try footMesh(gpa));
    out.set(.guitar, try guitar(gpa));
    out.set(.catrina_hat, try catrinaHat(gpa));
    out.set(.dress, try dress(gpa));
    out.set(.poncho, try poncho(gpa));
    out.set(.ranchero_hat, try rancheroHat(gpa));
    out.set(.bow, try bow(gpa));
    for (std.enums.values(Part)) |part| tileUv(out.getPtr(part), if (part == .skull or part == .jaw) 3.2 else 5.5);
    return out;
}

/// Gives every part a texture that follows its shape, including the skull, which has no UVs of its own.
fn tileUv(mesh: *Mesh, scale: f32) void {
    for (@constCast(mesh.vertices)) |*v| {
        v.uv = .{ v.position.x * scale + v.position.z * scale * 0.35 + 0.5, v.position.y * scale + 0.5 };
    }
}

/// Hangs down from the origin. Lower limbs have two bones side by side.
fn limb(gpa: Allocator, length: f32, r: f32, double: bool) !Mesh {
    var b: Builder = .{ .gpa = gpa };
    const thin = r * 0.55;
    const profile = [_][2]f32{ .{ 0, r }, .{ r * 0.9, r * 0.6 }, .{ r, 0 }, .{ r * 0.8, -r * 0.9 }, .{ thin, -r * 2.2 }, .{ thin * 0.9, -length / 2 }, .{ thin, -length + r * 2.2 }, .{ r * 0.8, -length + r * 0.9 }, .{ r, -length }, .{ r * 0.8, -length - r * 0.6 }, .{ 0, -length - r * 0.9 } };
    const shaft = try shapes.lathe(gpa, &profile, .{ .segments = 16, .smooth = 1.6 });
    defer shaft.deinit(gpa);
    if (double) {
        try b.add(.{}, shaft, .init(-r * 0.55, 0, 0), .init(0.85, 1, 0.85), bone);
        try b.add(.{}, shaft, .init(r * 0.75, -0.02, 0), .init(0.6, 0.93, 0.6), bone);
    } else try b.add(.{}, shaft, .zero, .one, bone);
    return b.finish();
}

fn ball(b: *Builder, f: Frame, p: Vec3, scale: Vec3, color: Vec3) !void {
    try b.take(f, try shapes.sphere(b.gpa, .{ .radius = 1, .segments = 12, .rings = 8 }), p, scale, color);
}

fn handMesh(gpa: Allocator) !Mesh {
    var b: Builder = .{ .gpa = gpa };
    try ball(&b, .{}, .init(0, -0.05, 0), .init(0.032, 0.045, 0.024), bone);
    for (0..4) |i| {
        const x = -0.027 + 0.018 * @as(f32, @floatFromInt(i));
        const finger = [_]Vec3{ .init(x, -0.07, 0), .init(x * 1.2, -0.115, -0.012), .init(x * 1.25, -0.145, -0.035) };
        try b.take(.{}, try shapes.tube(gpa, &finger, .{ .radius = 0.0085, .segments = 6 }), .zero, .one, bone);
    }
    const thumb = [_]Vec3{ .init(-0.025, -0.04, 0), .init(-0.055, -0.07, -0.015), .init(-0.05, -0.1, -0.03) };
    try b.take(.{}, try shapes.tube(gpa, &thumb, .{ .radius = 0.0095, .segments = 6 }), .zero, .one, bone);
    return b.finish();
}

/// A pointed boot.
fn footMesh(gpa: Allocator) !Mesh {
    var b: Builder = .{ .gpa = gpa };
    const leather = hex(0x5a2417);
    try b.take(.{}, try shapes.cylinder(gpa, .{ .top_radius = 0.075, .bottom_radius = 0.055, .height = 0.16, .segments = 12 }), .init(0, 0.04, 0.005), .one, leather);
    try b.take(.{}, try shapes.torus(gpa, .{ .radius = 0.07, .tube_radius = 0.012, .segments = 14, .tube_segments = 6 }), .init(0, 0.12, 0.005), .one, gold);
    try ball(&b, .{}, .init(0, -0.025, -0.05), .init(0.055, 0.045, 0.12), leather);
    try ball(&b, .{}, .init(0, -0.03, -0.155), .init(0.028, 0.026, 0.05), gold);
    try b.box(.{}, .init(0, -0.055, 0.03), .init(0.035, 0.015, 0.03), dark);
    return b.finish();
}

fn pelvis(gpa: Allocator) !Mesh {
    var b: Builder = .{ .gpa = gpa };
    for ([_]f32{ -1, 1 }) |s| {
        const f = (Frame{ .p = .init(s * 0.07, 0, 0) }).turned(rotZ(s * 0.5));
        try ball(&b, f, .zero, .init(0.045, 0.085, 0.07), bone);
    }
    try ball(&b, .{}, .init(0, -0.03, 0.03), .init(0.05, 0.06, 0.035), bone);
    // A red sash that hangs down on one side.
    const red = hex(0xc21f3a);
    try b.take(.{}, try shapes.torus(gpa, .{ .radius = 0.115, .tube_radius = 0.032, .segments = 20, .tube_segments = 8 }), .init(0, 0.055, 0), .init(1.05, 1.1, 0.85), red);
    try ball(&b, .{}, .init(-0.12, 0.05, -0.05), .splat(0.035), red);
    for ([_]f32{ 0.05, -0.12 }, [_]f32{ 0.13, 0.1 }) |turn, half| {
        const f = (Frame{ .p = .init(-0.135, 0.04, -0.05) }).turned(rotZ(turn));
        try b.box(f, .init(0, -half, 0), .init(0.026, half, 0.008), red);
        try b.box(f, .init(0, -2 * half, 0), .init(0.027, 0.015, 0.009), gold);
    }
    try b.box(.{}, .init(0, 0.055, -0.125), .init(0.035, 0.028, 0.012), gold);
    return b.finish();
}

fn chestMesh(gpa: Allocator) !Mesh {
    var b: Builder = .{ .gpa = gpa };
    for (0..9) |i| {
        const y = -0.05 + 0.062 * @as(f32, @floatFromInt(i));
        const z = 0.05 + 0.02 * @sin(y * 7);
        try ball(&b, .{}, .init(0, y, z), .init(0.032, 0.026, 0.032), bone);
        try ball(&b, .{}, .init(0, y, z + 0.035), .init(0.01, 0.012, 0.025), bone);
    }
    for (0..5) |i| {
        const n: f32 = @floatFromInt(i);
        const y = 0.15 + 0.062 * n;
        const wide = 0.155 - 0.012 * @abs(n - 1.5) - 0.01 * n;
        for ([_]f32{ -1, 1 }) |s| {
            var points: [9]Vec3 = undefined;
            for (&points, 0..) |*p, k| {
                const a = std.math.pi * 0.92 * @as(f32, @floatFromInt(k)) / 8;
                p.* = .init(s * wide * @sin(a), y - 0.07 * @sin(a / 2), 0.055 * @cos(a) * 1.9 - 0.035);
            }
            try b.take(.{}, try shapes.tube(gpa, &points, .{ .radius = 0.0125, .segments = 7 }), .zero, .one, bone);
        }
    }
    try ball(&b, .{}, .init(0, 0.22, -0.135), .init(0.022, 0.12, 0.013), bone);
    for ([_]f32{ -1, 1 }) |s| {
        const collar = [_]Vec3{ .init(0, 0.415, -0.09), .init(s * 0.1, 0.44, -0.06), .init(s * 0.2, 0.425, 0) };
        try b.take(.{}, try shapes.tube(gpa, &collar, .{ .radius = 0.015, .segments = 7 }), .zero, .one, bone);
        try ball(&b, .{}, .init(s * 0.12, 0.34, 0.09), .init(0.055, 0.08, 0.014), bone);
        // Short open jacket, with silver buttons.
        const cloth = hex(0x1d1a2e);
        const f = (Frame{ .p = .init(s * 0.2, 0.44, 0) }).turned(rotZ(s * -0.45));
        try ball(&b, f, .zero, .init(0.075, 0.035, 0.075), cloth);
        try ball(&b, f, .init(s * 0.05, 0.005, 0), .init(0.03, 0.036, 0.06), gold);
    }
    // The bow tie of a mariachi.
    const red = hex(0xd9203f);
    for ([_]f32{ -1, 1 }) |s| {
        try ball(&b, .{ .q = rotZ(s * 0.2) }, .init(s * 0.065, 0.42, -0.125), .init(0.065, 0.038, 0.022), red);
        try ball(&b, .{ .q = rotZ(s * 0.35) }, .init(s * 0.17, 0.32, -0.13), .init(0.022, 0.07, 0.01), red);
    }
    try ball(&b, .{}, .init(0, 0.42, -0.14), .splat(0.026), gold);
    return b.finish();
}

const SkullField = struct {
    pub fn distance(_: SkullField, p: Vec3) f32 {
        var d = sdf.sphere(p.sub(.init(0, 0.2, 0.025)).mul(.init(1.06, 1.05, 0.95)), 0.17);
        d = sdf.join(d, sdf.box(p.sub(.init(0, 0.09, -0.07)), .init(0.05, 0.03, 0.03)) - 0.045, 0.1);
        for ([_]f32{ -1, 1 }) |s| {
            d = sdf.join(d, sdf.sphere(p.sub(.init(s * 0.1, 0.115, -0.09)), 0.035), 0.05);
            d = sdf.without(d, sdf.sphere(p.sub(.init(s * 0.068, 0.175, -0.15)), 0.05), 0.02);
        }
        d = sdf.without(d, sdf.capsule(p, .init(-0.012, 0.095, -0.17), .init(0, 0.125, -0.17), 0.014), 0.01);
        d = sdf.without(d, sdf.capsule(p, .init(0.012, 0.095, -0.17), .init(0, 0.125, -0.17), 0.014), 0.01);
        return d;
    }
};

fn skull(gpa: Allocator) !Mesh {
    var b: Builder = .{ .gpa = gpa };
    try b.take(.{}, try sdf.mesh(gpa, .{ .min = .init(-0.22, -0.02, -0.22), .max = .init(0.22, 0.42, 0.24) }, 44, SkullField{}), .zero, .one, bone);
    const paint = [_]Vec3{ hex(0xe0218a), hex(0x1496bb), hex(0xf08a1d) };
    for ([_]f32{ -1, 1 }) |s| {
        try ball(&b, .{}, .init(s * 0.068, 0.175, -0.125), .init(0.045, 0.045, 0.02), dark);
        // Petals around the eyes.
        for (0..10) |i| {
            const a = std.math.tau * @as(f32, @floatFromInt(i)) / 10;
            const x = s * 0.068 + 0.058 * @cos(a);
            const y = 0.175 + 0.058 * @sin(a);
            try onSkull(&b, x, y, 0.0165, paint[i % 2]);
        }
    }
    // A flower on the forehead, and dots on the cheeks and chin.
    for (0..6) |i| {
        const a = std.math.tau * @as(f32, @floatFromInt(i)) / 6;
        try onSkull(&b, 0.024 * @cos(a), 0.265 + 0.024 * @sin(a), 0.0145, paint[2]);
    }
    try onSkull(&b, 0, 0.265, 0.011, paint[0]);
    for ([_]f32{ -1, 1 }) |s| for (0..3) |i| {
        try onSkull(&b, s * (0.095 + 0.008 * @as(f32, @floatFromInt(i))), 0.1 - 0.018 * @as(f32, @floatFromInt(i)), 0.007, paint[i]);
    };
    for (0..7) |i| try tooth(&b, i, 0.032);
    return b.finish();
}

/// A flat dot on the front of the skull.
fn onSkull(b: *Builder, x: f32, y: f32, r: f32, color: Vec3) !void {
    const field: SkullField = .{};
    var p: Vec3 = .init(x, y, -0.3);
    for (0..24) |_| p.z += field.distance(p) * 0.8;
    if (p.z > 0.05) return;
    const h = 0.002;
    const n = Vec3.init(
        field.distance(p.add(.init(h, 0, 0))) - field.distance(p.sub(.init(h, 0, 0))),
        field.distance(p.add(.init(0, h, 0))) - field.distance(p.sub(.init(0, h, 0))),
        field.distance(p.add(.init(0, 0, h))) - field.distance(p.sub(.init(0, 0, h))),
    ).normalize();
    try ball(b, .{ .p = p, .q = .lookRotation(n, .init(0, 1, 0)) }, .zero, .init(r, r, 0.004), color);
}

fn tooth(b: *Builder, i: usize, y: f32) !void {
    const a = (@as(f32, @floatFromInt(i)) - 3) * 0.27;
    const f = (Frame{ .p = .init(0, 0, -0.045) }).turned(rotY(-a));
    try b.box(f, .init(0, y, -0.088), .init(0.0105, 0.017, 0.008), hex(0xfffaf0));
}

fn jaw(gpa: Allocator) !Mesh {
    var b: Builder = .{ .gpa = gpa };
    var points: [11]Vec3 = undefined;
    for (&points, 0..) |*p, i| {
        const t = @as(f32, @floatFromInt(i)) / 5 - 1;
        const a = t * 1.75;
        p.* = .init(0.1 * @sin(a), -0.115 + 0.1 * std.math.pow(f32, @abs(t), 3), -0.035 - 0.085 * @cos(a));
    }
    try b.take(.{}, try shapes.tube(gpa, &points, .{ .radius = 0.024, .segments = 9 }), .zero, .one, bone);
    try ball(&b, .{}, .init(0, -0.125, -0.12), .init(0.04, 0.028, 0.025), bone);
    for (0..7) |i| {
        const a = (@as(f32, @floatFromInt(i)) - 3) * 0.27;
        const f = (Frame{ .p = .init(0, 0, -0.025) }).turned(rotY(-a));
        try b.box(f, .init(0, -0.087, -0.086), .init(0.01, 0.014, 0.007), hex(0xfffaf0));
    }
    return b.finish();
}

fn eyes(gpa: Allocator) !Mesh {
    var b: Builder = .{ .gpa = gpa };
    for ([_]f32{ -1, 1 }) |s| try ball(&b, .{}, .init(s * 0.066, 0.175, -0.142), .splat(0.0135), .one);
    return b.finish();
}

fn hat(gpa: Allocator) !Mesh {
    var b: Builder = .{ .gpa = gpa };
    const felt = hex(0x241a33);
    const crown = [_][2]f32{ .{ 0, 0.25 }, .{ 0.05, 0.245 }, .{ 0.085, 0.2 }, .{ 0.125, 0.05 }, .{ 0.165, 0 }, .{ 0.27, -0.025 }, .{ 0.37, 0.01 }, .{ 0.43, 0.085 }, .{ 0.44, 0.075 }, .{ 0.375, -0.01 }, .{ 0.27, -0.045 }, .{ 0.13, -0.03 }, .{ 0, -0.03 } };
    try b.take(.{}, try shapes.lathe(gpa, &crown, .{ .segments = 36, .smooth = 1 }), .zero, .one, felt);
    const ring = struct {
        fn ring(to: *Builder, r: f32, tube: f32, y: f32, color: Vec3) !void {
            try to.take(.{}, try shapes.torus(to.gpa, .{ .radius = r, .tube_radius = tube, .segments = 40, .tube_segments = 6 }), .init(0, y, 0), .one, color);
        }
    }.ring;
    try ring(&b, 0.436, 0.013, 0.083, gold);
    try ring(&b, 0.33, 0.007, -0.006, gold);
    try ring(&b, 0.133, 0.02, 0.04, hex(0xd9203f));
    try ring(&b, 0.125, 0.007, 0.068, gold);
    for (0..14) |i| {
        const a = std.math.tau * @as(f32, @floatFromInt(i)) / 14;
        try ball(&b, .{}, .init(0.235 * @cos(a), -0.012, 0.235 * @sin(a)), .init(0.02, 0.008, 0.02), if (i % 2 == 0) gold else hex(0xe0218a));
    }
    // A marigold in the band.
    for (0..7) |i| {
        const a = std.math.tau * @as(f32, @floatFromInt(i)) / 7;
        try ball(&b, .{}, .init(0.125, 0.06 + 0.026 * @sin(a), -0.075 + 0.026 * @cos(a)), .splat(0.021), hex(0xff8a00));
    }
    return b.finish();
}

/// Hangs down from the end of its neck, with the front towards -Z.
fn guitar(gpa: Allocator) !Mesh {
    var b: Builder = .{ .gpa = gpa };
    const wood = hex(0xc9762b);
    var outline: [36][2]f32 = undefined;
    for (&outline, 0..) |*p, i| {
        const a = std.math.tau * @as(f32, @floatFromInt(i)) / outline.len;
        const y = 0.22 * @cos(a);
        // Wider at the bottom, with a waist.
        const w = 0.125 + 0.035 * -@cos(a) - 0.042 * @exp(-std.math.pow(f32, (y - 0.03) / 0.055, 2));
        p.* = .{ -w * std.math.sign(@sin(a)) * @sqrt(@abs(@sin(a))), y - 0.62 };
    }
    try b.take(.{}, try shapes.extrude(gpa, &.{&outline}, .{ .depth = 0.085, .smooth = 0.9 }), .zero, .one, wood);
    try b.take(.{}, try shapes.extrude(gpa, &.{&outline}, .{ .depth = 0.07, .smooth = 0.9 }), .init(0, -0.0186, 0), .init(1.03, 1.03, 1), hex(0x4a2412));
    const flat: Frame = .{ .q = rotX(std.math.pi / 2.0) };
    try b.take(flat, try shapes.cylinder(gpa, .{ .top_radius = 0.045, .bottom_radius = 0.045, .height = 0.004, .segments = 20 }), .init(0, -0.0435, 0.57), .one, dark);
    try b.take(flat, try shapes.torus(gpa, .{ .radius = 0.05, .tube_radius = 0.005, .segments = 24, .tube_segments = 5 }), .init(0, -0.043, 0.57), .one, hex(0x1496bb));
    try b.box(.{}, .init(0, -0.74, -0.048), .init(0.05, 0.01, 0.008), dark);
    try b.box(.{}, .init(0, -0.27, -0.035), .init(0.022, 0.22, 0.016), hex(0x3a1d10));
    try b.box(.{}, .init(0, -0.01, -0.03), .init(0.036, 0.06, 0.013), wood);
    for ([_]f32{ -1, 1 }) |s| for (0..3) |i| try ball(&b, .{}, .init(s * 0.045, -0.045 + 0.035 * @as(f32, @floatFromInt(i)), -0.03), .splat(0.01), gold);
    for (0..6) |i| try b.box(.{}, .init(-0.0125 + 0.005 * @as(f32, @floatFromInt(i)), -0.38, -0.055), .init(0.0008, 0.36, 0.0008), hex(0xeeeeee));
    // Painted flowers.
    for ([_][2]f32{ .{ -0.09, -0.72 }, .{ 0.09, -0.72 }, .{ 0.08, -0.5 }, .{ -0.08, -0.5 } }, 0..) |p, k| for (0..5) |i| {
        const a = std.math.tau * @as(f32, @floatFromInt(i)) / 5;
        try ball(&b, .{}, .init(p[0] + 0.015 * @cos(a), p[1] + 0.015 * @sin(a), -0.0435), .init(0.0095, 0.0095, 0.002), if (k % 2 == 0) hex(0xe0218a) else hex(0xf5ead0));
    };
    return b.finish();
}

fn catrinaHat(gpa: Allocator) !Mesh {
    var b: Builder = .{ .gpa = gpa };
    const felt = hex(0x3a1848);
    const brim = [_][2]f32{ .{ 0, 0.08 }, .{ 0.12, 0.07 }, .{ 0.28, 0.02 }, .{ 0.52, 0.06 }, .{ 0.54, 0.02 }, .{ 0.28, -0.02 }, .{ 0.12, 0.02 }, .{ 0, 0.02 } };
    try b.take(.{}, try shapes.lathe(gpa, &brim, .{ .segments = 28, .smooth = 1 }), .zero, .one, felt);
    try b.take(.{}, try shapes.cylinder(gpa, .{ .top_radius = 0.13, .bottom_radius = 0.15, .height = 0.16, .segments = 16 }), .init(0, 0.1, 0), .one, felt);
    for (0..12) |i| {
        const a = std.math.tau * @as(f32, @floatFromInt(i)) / 12;
        const color = if (i % 3 == 0) hex(0xe0218a) else if (i % 3 == 1) hex(0xff8a00) else hex(0xf5c518);
        try ball(&b, .{}, .init(0.2 * @cos(a), 0.08, 0.2 * @sin(a)), .splat(0.045), color);
    }
    try ball(&b, .{}, .init(0, 0.2, -0.08), .splat(0.05), hex(0xe0218a));
    return b.finish();
}

fn dress(gpa: Allocator) !Mesh {
    var b: Builder = .{ .gpa = gpa };
    const cloth = hex(0xc2247a);
    const skirt = [_][2]f32{ .{ 0.12, 0.08 }, .{ 0.16, 0.02 }, .{ 0.28, -0.28 }, .{ 0.34, -0.52 }, .{ 0.32, -0.54 }, .{ 0.14, -0.08 }, .{ 0, -0.08 } };
    try b.take(.{}, try shapes.lathe(gpa, &skirt, .{ .segments = 20, .smooth = 1 }), .zero, .one, cloth);
    try b.take(.{}, try shapes.torus(gpa, .{ .radius = 0.13, .tube_radius = 0.02, .segments = 16, .tube_segments = 6 }), .init(0, 0.06, 0), .one, gold);
    return b.finish();
}

fn poncho(gpa: Allocator) !Mesh {
    var b: Builder = .{ .gpa = gpa };
    const cloth = hex(0xc45c2a);
    try b.box(.{}, .init(0, 0.18, 0), .init(0.28, 0.22, 0.16), cloth);
    try b.box(.{}, .init(0, 0.02, 0), .init(0.3, 0.04, 0.17), hex(0xf0cf65));
    try b.box(.{}, .init(0, 0.34, -0.02), .init(0.1, 0.06, 0.08), cloth);
    return b.finish();
}

fn rancheroHat(gpa: Allocator) !Mesh {
    var b: Builder = .{ .gpa = gpa };
    const felt = hex(0x5a3a22);
    const crown = [_][2]f32{ .{ 0, 0.2 }, .{ 0.08, 0.18 }, .{ 0.12, 0.04 }, .{ 0.28, -0.01 }, .{ 0.3, 0.03 }, .{ 0.12, -0.03 }, .{ 0, -0.03 } };
    try b.take(.{}, try shapes.lathe(gpa, &crown, .{ .segments = 24, .smooth = 1 }), .zero, .one, felt);
    try b.take(.{}, try shapes.torus(gpa, .{ .radius = 0.125, .tube_radius = 0.014, .segments = 20, .tube_segments = 6 }), .init(0, 0.04, 0), .one, hex(0xc9a227));
    return b.finish();
}

fn bow(gpa: Allocator) !Mesh {
    var b: Builder = .{ .gpa = gpa };
    const pink = hex(0xf0288f);
    try ball(&b, .{}, .init(-0.07, 0.28, 0.02), .init(0.07, 0.045, 0.03), pink);
    try ball(&b, .{}, .init(0.07, 0.28, 0.02), .init(0.07, 0.045, 0.03), pink);
    try ball(&b, .{}, .init(0, 0.28, 0.02), .splat(0.028), gold);
    try b.box(.{}, .init(-0.03, 0.18, 0.03), .init(0.018, 0.08, 0.01), pink);
    try b.box(.{}, .init(0.03, 0.18, 0.03), .init(0.018, 0.08, 0.01), pink);
    return b.finish();
}
