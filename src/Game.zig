//! The rules of the game. Knows nothing about browsers: it takes `Controls` and gives a `Scene`.

const std = @import("std");
const zenity = @import("zenity");
const geo = @import("geo.zig");
pub const City = @import("City.zig");
pub const cities = @import("cities.zig");
pub const calaca = @import("calaca.zig");
const foes_mod = @import("foes.zig");
const textures_mod = @import("textures.zig");
const sounds_mod = @import("sounds.zig");
const hud = @import("hud.zig");
const Allocator = std.mem.Allocator;
const Vec3 = zenity.Vec3;
const Quat = zenity.Quat;
const Frame = geo.Frame;
const hex = geo.hex;
const physics = zenity.physics;
const Instance = zenity.Instance;
const Material = zenity.Material;

const Game = @This();

pub const step = 1.0 / 60.0;
pub const max_health = 5;
const gravity = 24.0;
const wall_layer = 1;
const strike_time = 0.42;
const collapse_time = 2.4;
/// How long the way into a city and out of it takes.
const fade_time = 1.1;

pub const Controls = struct {
    /// Right and forward, up to 1.
    move: [2]f32 = .{ 0, 0 },
    /// Turns of the camera in radians, right and up.
    look: [2]f32 = .{ 0, 0 },
    run: bool = false,
    jump: bool = false,
    jump_held: bool = false,
    attack: bool = false,
    confirm: bool = false,
    pause: bool = false,
    mute: bool = false,
    map: bool = false,
    /// -1 or 1 to choose another character on the title.
    cycle: i8 = 0,
    /// How far to move the volume while paused, from keys.
    volume_nudge: f32 = 0,
    click: bool = false,
    pointer: ?[2]f32 = null,
    screen: [2]f32 = .{ 1280, 720 },
    scale: f32 = 1,
};

pub const Phase = enum { title, playing, paused, leaving, won };

const Player = struct {
    body: physics.Character,
    before: Vec3,
    velocity: Vec3 = .zero,
    facing: f32 = 0,
    health: u32 = max_health,
    /// Seconds left in which nothing hurts.
    safe: f32 = 0,
    stagger: f32 = 0,
    /// Seconds since the swing began.
    strike: ?f32 = null,
    /// Counts swings, so that each hits an enemy once.
    swings: u32 = 0,
    jump_wanted: f32 = 0,
    strike_wanted: f32 = 0,
    ground_time: f32 = 0,
    air_jumps: u32 = 0,
    phase: f32 = 0,
    stepped: f32 = 0,
    /// Seconds since the bones fell apart.
    dead: ?f32 = null,
    pose: calaca.Pose = .{},
};

pub const Foe = struct {
    kind: City.FoeKind,
    body: ?physics.Character,
    position: Vec3,
    before: Vec3,
    home: Vec3,
    facing: f32 = 0,
    health: i32,
    state: enum { calm, chase, windup, charge, rest } = .calm,
    timer: f32 = 0,
    aim: Vec3 = .zero,
    push: Vec3 = .zero,
    phase: f32 = 0,
    flash: f32 = 0,
    hit_by: u32 = 0,

    const Traits = struct { health: i32, radius: f32, height: f32, coins: u32, sight: f32 };

    fn traits(f: Foe) Traits {
        return switch (f.kind) {
            .burro => .{ .health = 2, .radius = 0.4, .height = 1.3, .coins = 2, .sight = 11 },
            .nopal => .{ .health = 3, .radius = 0.5, .height = 1.9, .coins = 3, .sight = 17 },
            .bull => .{ .health = 8, .radius = 0.8, .height = 1.9, .coins = 10, .sight = 16 },
        };
    }
};

pub const Coin = struct { position: Vec3, velocity: Vec3 = .zero, floor: ?f32 = null, taken: bool = false };

const Folk = struct {
    kind: calaca.Kind,
    body: physics.Character,
    position: Vec3,
    before: Vec3,
    home: Vec3,
    aim: Vec3,
    facing: f32 = 0,
    phase: f32 = 0,
    timer: f32 = 0,
    pose: calaca.Pose = .{},
};
const Tuna = struct { position: Vec3, velocity: Vec3, age: f32 = 0 };
const Bit = struct { position: Vec3, velocity: Vec3, color: Vec3, size: f32, age: f32 = 0, life: f32, floor: f32, spin: f32 };

gpa: Allocator,
textures: textures_mod.Set,
font: zenity.Font.Loaded,
sounds: sounds_mod.Set,
bones: calaca.Meshes,
parts: foes_mod.Meshes,
/// Of the city.
surfaces: std.EnumArray(City.Surface, Material),
plain: Material = .{},
bone: Material = .{ .shading = .physical, .roughness = 0.48 },
cloth: Material = .{ .shading = .physical, .roughness = 0.78 },
leather: Material = .{ .shading = .physical, .roughness = 0.42 },
felt: Material = .{ .shading = .physical, .roughness = 0.7 },
gold: Material = .{ .shading = .physical, .roughness = 0.3, .metallic = 0.35, .emissive = .init(0.28, 0.17, 0.02) },
glow: Material = .{ .shading = .unlit },
paper: Material,
swirl: Material = .{ .shading = .unlit, .alpha = .add, .opacity = 0.5, .double_sided = true },
beam: Material = .{ .shading = .unlit, .alpha = .add, .opacity = 0.16, .double_sided = true },
cube: zenity.Mesh = zenity.meshes.cube,
flag: zenity.Mesh = zenity.meshes.quad,
coin: zenity.Mesh,
bread: zenity.Mesh,
shovel: zenity.Mesh,
disc: zenity.Mesh,
column: zenity.Mesh,

world: physics.World,
city: City,
city_index: usize = 0,
/// The caller has to call `enter` with this, and tell its renderer.
wanted: ?usize = null,

phase: Phase = .title,
player: Player,
foes: std.ArrayList(Foe) = .empty,
folk: std.ArrayList(Folk) = .empty,
coins: std.ArrayList(Coin) = .empty,
treats: std.ArrayList(Coin) = .empty,
tunas: std.ArrayList(Tuna) = .empty,
bits: std.ArrayList(Bit) = .empty,

purse: u32 = 0,
total_coins: u32 = 0,
foes_beaten: u32 = 0,
arch_open: bool = false,
bull_beaten: bool = false,
church_visited: bool = false,
shovel_found: bool = false,
show_map: bool = false,
character: calaca.Kind = .charro,
/// Seconds since then.
arch_age: f32 = 0,
/// Seconds of play, since the city was entered, and since the last change of `phase`.
clock: f64 = 0,
city_time: f32 = 0,
phase_time: f32 = 0,
/// Always goes on, for what moves by itself.
time: f32 = 0,
behind: f32 = 0,
freeze: f32 = 0,
shake: f32 = 0,
coin_flash: f32 = 0,
hurt_flash: f32 = 0,

yaw: f32 = 0,
pitch: f32 = -0.22,
distance: f32 = 6,
eye_target: Vec3 = .zero,
/// The camera of the last frame.
camera: zenity.Camera = .{ .position = .init(0, 2, 5) },

prng: std.Random.DefaultPrng = .init(7),
music: ?zenity.Mixer.Id = null,
muted: bool = false,
volume: f32 = 1,
touch: bool = false,
mixer: ?*zenity.Mixer = null,

instances: std.ArrayList(Instance) = .empty,
lights: std.ArrayList(zenity.PointLight) = .empty,
rects: std.ArrayList(zenity.Rect) = .empty,

/// The game must not move in memory afterwards, since materials point into it.
pub fn init(g: *Game, gpa: Allocator, first: usize) !void {
    g.* = .{
        .gpa = gpa,
        .textures = try textures_mod.make(gpa),
        .font = try zenity.Font.fromTrueType(gpa, @embedFile("font"), .{ .size = 56 }),
        .sounds = try sounds_mod.make(gpa),
        .bones = try calaca.build(gpa),
        .parts = try foes_mod.build(gpa),
        .surfaces = .initFill(.{}),
        .paper = .{ .double_sided = true, .alpha = .{ .cutout = 0.5 }, .color_texture = undefined },
        .coin = try coinMesh(gpa),
        .bread = try breadMesh(gpa),
        .shovel = try shovelMesh(gpa),
        .disc = try zenity.shapes.cylinder(gpa, .{ .top_radius = 1, .bottom_radius = 1, .height = 0.02, .segments = 7 }),
        .column = try zenity.shapes.cylinder(gpa, .{ .top_radius = 1, .bottom_radius = 1, .height = 1, .segments = 20, .caps = false }),
        .world = undefined,
        .city = undefined,
        .player = undefined,
    };
    g.paper.color_texture = g.textures.getPtr(.papel);
    inline for (.{ .plaster, .cobble, .paver, .roof, .wood, .stone, .talavera }) |name| {
        g.surfaces.getPtr(name).color_texture = g.textures.getPtr(name);
    }
    g.surfaces.getPtr(.glow).shading = .unlit;
    g.bone.color_texture = g.textures.getPtr(.bone);
    g.bone.normal_texture = g.textures.getPtr(.bone_n);
    g.bone.normal_scale = 1.1;
    g.cloth.color_texture = g.textures.getPtr(.cloth);
    g.cloth.normal_texture = g.textures.getPtr(.cloth_n);
    g.cloth.normal_scale = 1.2;
    g.leather.color_texture = g.textures.getPtr(.leather);
    g.leather.normal_texture = g.textures.getPtr(.leather_n);
    g.leather.normal_scale = 1.3;
    g.felt.color_texture = g.textures.getPtr(.felt);
    g.felt.normal_texture = g.textures.getPtr(.felt_n);
    g.felt.normal_scale = 1;
    try g.build(first);
}

/// Meshes that stay the same in every city.
pub fn meshes(g: *Game, out: *std.ArrayList(*const zenity.Mesh)) !void {
    for (std.enums.values(calaca.Part)) |p| try out.append(g.gpa, g.bones.getPtr(p));
    for (std.enums.values(foes_mod.Part)) |p| try out.append(g.gpa, g.parts.getPtr(p));
    try out.appendSlice(g.gpa, &.{ &g.cube, &g.flag, &g.coin, &g.bread, &g.shovel, &g.disc, &g.column });
}

/// Leaves this city for another.
pub fn enter(g: *Game, index: usize) !void {
    g.city.deinit();
    g.world.deinit();
    try g.build(index);
}

fn build(g: *Game, index: usize) !void {
    g.world = .init(g.gpa);
    g.world.gravity = .init(0, -gravity, 0);
    g.city = try .init(g.gpa, &g.world, &cities.all[index], index + 1);
    g.city_index = index;
    g.wanted = null;
    g.city_time = 0;
    g.purse = 0;
    g.arch_open = false;
    g.bull_beaten = false;
    g.church_visited = false;
    g.shovel_found = false;
    g.show_map = false;
    for ([_]*std.ArrayList(Coin){ &g.coins, &g.treats }, [_][]const Vec3{ g.city.coins, g.city.treats }) |list, places| {
        list.clearRetainingCapacity();
        for (places) |p| try list.append(g.gpa, .{ .position = p });
    }
    g.tunas.clearRetainingCapacity();
    g.bits.clearRetainingCapacity();
    g.foes.clearRetainingCapacity();
    g.folk.clearRetainingCapacity();
    g.player = .{
        .body = try .init(&g.world, .{ .feet = g.city.start, .radius = 0.3, .height = 1.7, .layers = 2, .touches = wall_layer }),
        .before = undefined,
    };
    g.player.before = g.player.body.feet();
    for (g.city.foes) |s| {
        var f: Foe = .{ .kind = s.kind, .body = null, .position = s.position, .before = s.position, .home = s.position, .health = 0 };
        const t = f.traits();
        f.health = t.health;
        f.facing = g.prng.random().float(f32) * std.math.tau;
        if (s.kind == .nopal) {
            _ = try g.world.add(.{ .kind = .fixed, .shape = .{ .box = .init(1, 0.3, 1) }, .position = s.position.sub(.init(0, 0.35, 0)), .layers = 8 }, .{});
        } else f.body = try .init(&g.world, .{ .feet = s.position, .radius = t.radius, .height = @max(t.height, 2.05 * t.radius), .layers = 4, .touches = wall_layer });
        try g.foes.append(g.gpa, f);
    }
    try g.spawnFolk();
    // Looks towards the arch at first.
    const d = g.city.arch.sub(g.city.start);
    g.yaw = headingOf(d);
    g.player.facing = g.yaw;
    g.pitch = -0.2;
    g.eye_target = g.player.before.add(.init(0, 1.4, 0));
}

fn setPhase(g: *Game, p: Phase) void {
    g.phase = p;
    g.phase_time = 0;
}

pub fn theme(g: *const Game) *const cities.Theme {
    return g.city.theme;
}

fn headingOf(d: Vec3) f32 {
    return std.math.atan2(-d.x, -d.z);
}

fn ahead(yaw: f32) Vec3 {
    return .init(-@sin(yaw), 0, -@cos(yaw));
}

fn turnTowards(from: f32, to: f32, share: f32) f32 {
    const d = @mod(to - from + std.math.pi, std.math.tau) - std.math.pi;
    return from + d * share;
}

fn play(g: *Game, name: sounds_mod.Name, volume: f32, source: ?Vec3) void {
    const m = g.mixer orelse return;
    const speed = if (name == .music) @as(f32, 1) else 0.94 + 0.12 * g.prng.random().float(f32);
    _ = m.play(g.sounds.getPtr(name), .{ .volume = volume, .speed = speed, .source = if (source) |p| .{ .position = p, .near = 5, .far = 45 } else null });
}

/// Moves the game on by the time since the last frame.
pub fn update(g: *Game, passed: f32, c: Controls, mixer: ?*zenity.Mixer) !void {
    const seconds = std.math.clamp(passed, 0, 0.1);
    g.mixer = mixer;
    g.time += seconds;
    g.phase_time += seconds;
    if (mixer) |m| {
        if (c.mute) g.muted = !g.muted;
        m.volume = if (g.muted) 0 else g.volume;
        if (g.music == null and g.phase != .title) {
            g.music = m.play(g.sounds.getPtr(.music), .{ .volume = 0.3, .loop = true });
        }
        if (g.music) |id| if (m.get(id)) |o| {
            o.volume = if (g.phase == .paused) 0.08 else 0.3;
            o.speed = 0.9 + 0.04 * @as(f32, @floatFromInt(g.city_index));
        };
        m.listener = .{ .position = g.eye_target, .forward = g.camera.target.sub(g.camera.position).normalize() };
    }
    switch (g.phase) {
        .title => {
            if (c.cycle != 0) g.character = cycleKind(g.character, c.cycle);
            if (c.confirm) {
                g.setPhase(.playing);
                g.city_time = 0;
            }
        },
        .paused => {
            if (c.volume_nudge != 0) g.volume = std.math.clamp(g.volume + c.volume_nudge * 0.03, 0, 1);
            if (c.click) if (c.pointer) |p| {
                if (hud.volumeAt(c.screen[0], c.screen[1], c.scale, p)) |v| {
                    g.volume = v;
                    g.muted = false;
                } else if (hud.resumeAt(c.screen[0], c.screen[1], c.scale, p)) g.setPhase(.playing);
            };
            if (c.confirm or c.pause) g.setPhase(.playing);
        },
        .won => if (c.confirm and g.phase_time > 1.5) {
            g.clock = 0;
            g.total_coins = 0;
            g.foes_beaten = 0;
            g.wanted = 0;
            g.setPhase(.title);
        },
        .leaving => if (g.phase_time > fade_time) {
            if (g.city_index + 1 < cities.all.len) {
                g.wanted = g.city_index + 1;
                g.setPhase(.playing);
            } else g.setPhase(.won);
        },
        .playing => {
            if (c.map) g.show_map = !g.show_map;
            if (c.pause) return g.setPhase(.paused);
            g.yaw -= c.look[0];
            g.pitch = std.math.clamp(g.pitch + c.look[1], -1.25, 0.6);
            const p = &g.player;
            if (c.jump) p.jump_wanted = 0.14;
            if (c.attack) p.strike_wanted = 0.18;
        },
    }
    // Nothing goes on in a city that is about to go.
    if (g.phase == .paused or g.wanted != null) return;
    if (g.phase == .playing) g.clock += seconds;
    g.coin_flash = @max(0, g.coin_flash - 4 * seconds);
    g.hurt_flash = @max(0, g.hurt_flash - 2 * seconds);
    g.shake = @max(0, g.shake - 2.5 * seconds);
    // A short stop makes hits feel heavy.
    if (g.freeze > 0) {
        g.freeze -= seconds;
    } else {
        g.behind += seconds;
        while (g.behind >= step) : (g.behind -= step) try g.tick(if (g.phase == .playing) c else .{});
    }
    try g.moveCamera(seconds);
}

fn tick(g: *Game, c: Controls) !void {
    g.city_time += step;
    try g.movePlayer(c);
    try g.moveFolk();
    try g.moveFoes();
    try g.moveTunas();
    g.moveBits();
    if (g.phase != .playing) return;
    try g.collect();
    const feet = g.player.body.feet();
    for (g.city.doors) |*d| {
        var near = d.center.distance(feet.add(.init(0, 1, 0))) < 2.6;
        for (g.foes.items) |f| near = near or d.center.distance(f.position.add(.init(0, 1, 0))) < 1.5;
        if (near and d.open == 0) g.play(.door, 0.35, d.center);
        d.open = std.math.clamp(d.open + (if (near) @as(f32, 3.5) else -2.5) * step, 0, 1);
    }
    if (g.arch_open) g.arch_age += step;
    if (g.theme().visit_church and feet.distance(g.city.church_at) < 5.5 and feet.y < 2.2) g.church_visited = true;
    if (!g.shovel_found and g.player.dead == null and feet.distance(g.city.shovel) < 1.3) {
        g.shovel_found = true;
        g.play(.heal, 0.7, null);
        try g.burst(g.city.shovel, 12, &.{ hex(0xd8dde6), hex(0xffd24a) }, 2.2, g.city.shovel.y - 0.8);
    }
    if (!g.arch_open and g.missionDone()) {
        g.arch_open = true;
        g.arch_age = 0;
        g.play(.open, 1, null);
    }
    if (g.arch_open and g.player.dead == null and feet.distance(g.city.arch) < 1.2) {
        g.play(.open, 0.8, null);
        g.setPhase(.leaving);
    }
}

/// Only walls and floors stop anyone here, and those never move. So there is no need for `World.step`, and the
/// tree that finds them stays right when somebody walks. Making it again each time took most of a frame.
fn walkBody(g: *Game, body: *physics.Character, velocity: Vec3) !void {
    try body.update(&g.world, velocity, step);
    const b = g.world.get(body.body).?;
    b.position = body.position;
    b.velocity = .zero;
    g.world.is_current = true;
}

fn movePlayer(g: *Game, c: Controls) !void {
    const p = &g.player;
    p.before = p.body.feet();
    p.safe = @max(0, p.safe - step);
    p.stagger = @max(0, p.stagger - step);
    p.jump_wanted = @max(0, p.jump_wanted - step);
    p.strike_wanted = @max(0, p.strike_wanted - step);
    if (p.dead) |*t| {
        t.* += step;
        if (t.* > collapse_time) try g.revive();
        return;
    }
    const grounded = p.body.ground != null;
    p.ground_time = if (grounded) 0.1 else @max(0, p.ground_time - step);
    if (grounded) p.air_jumps = 1;

    var wish = ahead(g.yaw).scale(c.move[1]).add(ahead(g.yaw - std.math.pi / 2.0).scale(c.move[0]));
    const length = wish.length();
    if (length > 1) wish = wish.scale(1 / length);
    const pace = calaca.look(g.character);
    wish = wish.scale(if (c.run) pace.run else pace.walk);
    if (p.strike != null and grounded) wish = wish.scale(0.55);
    if (p.stagger > 0) wish = p.velocity.scale(0.94);
    const change = wish.sub(p.velocity);
    const most: f32 = (if (grounded) @as(f32, 55) else 24) * step;
    p.velocity = if (change.length() <= most) wish else p.velocity.add(change.normalize().scale(most));
    if (length > 0.1 and p.stagger == 0) p.facing = turnTowards(p.facing, headingOf(wish), if (p.strike != null) 0.08 else 0.22);

    if (p.jump_wanted > 0 and (p.ground_time > 0 or p.air_jumps > 0)) {
        const first = p.ground_time > 0;
        if (!first) p.air_jumps -= 1;
        p.jump_wanted = 0;
        p.ground_time = 0;
        p.body.rise = if (first) 8.8 else 8;
        p.body.ground = null;
        g.play(.jump, if (first) 0.5 else 0.65, null);
        try g.burst(p.before, 6, &.{hex(0xe8d8b8)}, 1.2, p.before.y);
    }
    if (!c.jump_held and p.body.rise > 4) p.body.rise -= 40 * step;

    if (p.strike) |*t| {
        t.* += step;
        if (t.* > strike_time) p.strike = null;
    }
    if (p.strike_wanted > 0 and p.strike == null and p.stagger == 0) {
        p.strike_wanted = 0;
        p.strike = 0;
        p.swings += 1;
        g.play(.swing, 0.7, null);
        // Turns to an enemy that is close.
        var nearest: f32 = 3.4;
        for (g.foes.items) |f| {
            const d = f.position.sub(p.before);
            if (d.length() < nearest and ahead(p.facing).dot(d.normalize()) > -0.2) {
                nearest = d.length();
                p.facing = headingOf(d);
            }
        }
    }

    const fell = p.body.rise;
    try g.walkBody(&p.body, p.velocity);
    const feet = p.body.feet();
    const speed = Vec3.init(feet.x - p.before.x, 0, feet.z - p.before.z).length() / step;
    // Walls take away the speed into them.
    if (speed < p.velocity.length() * 0.6 and p.stagger == 0) p.velocity = p.velocity.scale(0.8);
    if (p.body.ground != null) {
        if (!grounded and fell < -9) try g.burst(feet, 8, &.{hex(0xe8d8b8)}, 1.8, feet.y);
        p.phase += speed * step * 2.5 / (0.75 + 0.06 * speed);
        if (speed > 1 and p.phase - p.stepped > std.math.pi) {
            p.stepped = p.phase;
            g.play(.step, 0.35, null);
        }
    }
    if (feet.y < -8) try g.revive();

    // Bones follow the pose they should have, which blends movements.
    const effort = std.math.clamp((speed - 4.6) / 3, 0, 1);
    const pose = if (g.phase == .title or g.phase == .won) calaca.dance(g.time) else if (p.stagger > 0) calaca.hurt else if (p.strike) |t| calaca.strike(t / strike_time) else if (p.body.ground == null) (if (p.body.rise > 1) calaca.rise else calaca.fall(g.time)) else if (speed > 0.6) calaca.stride(p.phase, effort) else calaca.idle(g.time);
    p.pose = p.pose.mix(pose, if (p.strike != null) 0.5 else 0.25);
}

fn revive(g: *Game) !void {
    const p = &g.player;
    p.body.deinit(&g.world);
    p.* = .{
        .body = try .init(&g.world, .{ .feet = g.city.start, .radius = 0.3, .height = 1.7, .layers = 2, .touches = wall_layer }),
        .before = g.city.start,
        .facing = p.facing,
        .safe = 2.5,
        .swings = p.swings,
    };
    g.eye_target = g.city.start.add(.init(0, 1.4, 0));
    g.tunas.clearRetainingCapacity();
}

fn hurt(g: *Game, from: Vec3, push: f32) !void {
    const p = &g.player;
    if (p.safe > 0 or p.dead != null or g.phase != .playing) return;
    p.health -= 1;
    p.safe = 1.4;
    p.strike = null;
    g.shake = 0.6;
    g.hurt_flash = 1;
    g.play(.hurt, 0.8, null);
    const d = p.before.sub(from);
    try g.burst(p.before.add(.init(0, 1.1, 0)), 10, &.{ hex(0xf4ead2), hex(0xe0218a) }, 3, p.before.y);
    if (p.health == 0) {
        p.dead = 0;
        p.velocity = .zero;
        g.play(.burst, 0.8, null);
        return;
    }
    p.stagger = 0.3;
    p.velocity = Vec3.init(d.x, 0, d.z).normalize().scale(push);
    p.body.rise = 4;
    p.body.ground = null;
}

fn collect(g: *Game) !void {
    const p = &g.player;
    const chest = p.body.feet().add(.init(0, 0.9, 0));
    for ([_]*std.ArrayList(Coin){ &g.coins, &g.treats }, [_]bool{ false, true }) |list, eaten| for (list.items) |*c| {
        if (c.taken) continue;
        if (c.floor) |floor| {
            c.velocity.y -= 14 * step;
            c.position = c.position.add(c.velocity.scale(step));
            if (c.position.y < floor + 0.8) {
                c.position.y = floor + 0.8;
                c.velocity = .zero;
                c.floor = null;
            } else continue;
        }
        if (p.dead != null or (eaten and p.health == max_health)) continue;
        const d = chest.sub(c.position);
        const away = d.length();
        if (away < 2 and !eaten) c.position = c.position.add(d.scale(9 * step / @max(away, 0.4)));
        if (away > 0.8) continue;
        c.taken = true;
        if (eaten) {
            p.health += 1;
            g.play(.heal, 0.8, null);
            try g.burst(c.position, 10, &.{ hex(0xff8a00), hex(0xf5c518) }, 2, 0);
        } else {
            g.purse += 1;
            g.total_coins += 1;
            g.coin_flash = 1;
            g.play(.coin, 0.5, null);
            try g.burst(c.position, 5, &.{hex(0xffd24a)}, 1.6, c.position.y - 0.9);
        }
    };
}

/// Paper, sweets or dust that fly in all directions.
fn burst(g: *Game, at: Vec3, count: usize, colors: []const Vec3, speed: f32, floor: f32) !void {
    const random = g.prng.random();
    for (0..count) |_| {
        if (g.bits.items.len >= 600) return;
        const a = random.float(f32) * std.math.tau;
        const up = random.float(f32);
        try g.bits.append(g.gpa, .{
            .position = at,
            .velocity = .init(@cos(a) * speed * random.float(f32), speed * (0.4 + up), @sin(a) * speed * random.float(f32)),
            .color = colors[random.uintLessThan(usize, colors.len)],
            .size = 0.035 + 0.05 * random.float(f32),
            .life = 0.5 + 0.9 * random.float(f32),
            .floor = floor,
            .spin = 4 + 10 * random.float(f32),
        });
    }
}

fn moveBits(g: *Game) void {
    var i: usize = 0;
    while (i < g.bits.items.len) {
        const b = &g.bits.items[i];
        b.age += step;
        if (b.age > b.life) {
            _ = g.bits.swapRemove(i);
            continue;
        }
        b.velocity.y -= 11 * step;
        b.position = b.position.add(b.velocity.scale(step));
        if (b.position.y < b.floor + 0.03) {
            b.position.y = b.floor + 0.03;
            b.velocity = b.velocity.mul(.init(0.6, -0.3, 0.6));
        }
        i += 1;
    }
}

const sweets = [_]Vec3{ hex(0xe0218a), hex(0xf5c518), hex(0x14a5c4), hex(0xf2711c), hex(0x5cb531), hex(0x7a35b0), hex(0xffffff) };

/// Whether nothing solid is between two places.
fn sees(g: *Game, from: Vec3, to: Vec3) !bool {
    return try g.world.castRay(.{ .origin = from, .direction = to.sub(from) }, 1, .{ .layers = wall_layer }) == null;
}

fn moveFoes(g: *Game) !void {
    const p = &g.player;
    const hero = p.body.feet();
    const random = g.prng.random();
    const active = g.phase == .playing and p.dead == null;
    var i: usize = 0;
    while (i < g.foes.items.len) {
        const f = &g.foes.items[i];
        f.before = f.position;
        f.flash = @max(0, f.flash - 5 * step);
        const to = hero.sub(f.position);
        const flat: Vec3 = .init(to.x, 0, to.z);
        const away = flat.length();
        // Those far off stand still, which saves time.
        if (away > 45) {
            i += 1;
            continue;
        }
        const t = f.traits();
        f.timer -= step;
        const eyes = f.position.add(.init(0, t.height * 0.7, 0));
        const noticed = active and away < t.sight and @abs(to.y) < 3 and try g.sees(eyes, hero.add(.init(0, 1.2, 0)));
        var walk: Vec3 = .zero;
        switch (f.kind) {
            .nopal => {
                if (noticed) f.facing = turnTowards(f.facing, headingOf(to), 0.08);
                if (f.timer <= 0) {
                    if (f.state == .windup) {
                        f.state = .calm;
                        f.timer = 1.7;
                        if (noticed) {
                            const from = f.position.add(.init(0, 1.5, 0)).add(ahead(f.facing).scale(0.5));
                            const target = hero.add(p.velocity.scale(0.35)).add(.init(0, 1, 0));
                            const time = @max(0.35, target.distance(from) / 11);
                            const v = target.sub(from).scale(1 / time).add(.init(0, 3 * time, 0));
                            try g.tunas.append(g.gpa, .{ .position = from, .velocity = v });
                            g.play(.throw, 0.6, f.position);
                        }
                    } else if (noticed) {
                        f.state = .windup;
                        f.timer = 0.5;
                    } else f.timer = 0.3;
                }
            },
            .burro, .bull => {
                const bull = f.kind == .bull;
                switch (f.state) {
                    .calm => {
                        if (noticed) {
                            f.state = .chase;
                            f.timer = if (bull) 0.8 else 0.2;
                        } else {
                            if (f.timer <= 0) {
                                const a = random.float(f32) * std.math.tau;
                                f.aim = f.home.add(.init(3 * @cos(a), 0, 3 * @sin(a)));
                                f.timer = 2 + 2 * random.float(f32);
                            }
                            const d = f.aim.sub(f.position);
                            if (d.length() > 0.6 and f.timer < 2.4) walk = Vec3.init(d.x, 0, d.z).normalize().scale(1.3);
                        }
                    },
                    .chase => {
                        walk = flat.normalize().scale(if (bull) 2.2 else 3.5);
                        if (!noticed and f.timer < -3) f.state = .calm;
                        if (noticed and f.timer <= 0 and away < @as(f32, if (bull) 13 else 3)) {
                            f.state = .windup;
                            f.timer = if (bull) 0.85 else 0.42;
                            if (bull) g.play(.snort, 1, f.position);
                        }
                    },
                    .windup => {
                        f.facing = turnTowards(f.facing, headingOf(to), 0.14);
                        if (f.timer <= 0) {
                            f.state = .charge;
                            f.timer = if (bull) 1.5 else 0.42;
                            f.aim = ahead(f.facing);
                        }
                    },
                    .charge => {
                        walk = f.aim.scale(if (bull) 11.5 else 8);
                        if (f.timer <= 0) {
                            f.state = .rest;
                            f.timer = if (bull) 0.9 else 0.8;
                        }
                    },
                    .rest => if (f.timer <= 0) {
                        f.state = .chase;
                        f.timer = if (bull) 0.7 else 0.3;
                    },
                }
                f.push = f.push.scale(0.9);
                const body = &f.body.?;
                if (f.state != .windup and f.state != .charge and walk.length() > 0.2) f.facing = turnTowards(f.facing, headingOf(walk), 0.12);
                try g.walkBody(body, walk.add(f.push));
                f.position = body.feet();
                const moved = f.position.sub(f.before).length();
                f.phase += moved * (if (bull) @as(f32, 2.4) else 5);
                if (bull and f.state == .charge) {
                    if (random.float(f32) < 0.4) try g.burst(f.position, 1, &.{hex(0xe8d8b8)}, 1.5, f.position.y);
                    if (moved < 0.4 * walk.length() * step) {
                        // Into a wall, and dizzy.
                        f.state = .rest;
                        f.timer = 2.2;
                        g.shake = @max(g.shake, 0.8 - away * 0.03);
                        g.play(.hit, 1, f.position);
                        try g.burst(eyes, 14, &.{hex(0xd8c3a5)}, 3.5, f.position.y);
                    }
                }
            },
        }

        if (active) {
            // The guitar reaches what is in front.
            const over = hero.y - f.position.y;
            if (p.strike) |s| if (s > 0.09 and s < 0.3 and f.hit_by != p.swings and away < 1.75 + t.radius and over > -1.6 and over < t.height + 0.3) {
                if (away < 0.6 or ahead(p.facing).dot(flat.normalize().negate()) > 0.1) {
                    f.hit_by = p.swings;
                    try g.strikeFoe(f, 1, ahead(p.facing));
                }
            };
            const touching = away < t.radius + 0.38 and over > -1.6 and over < t.height;
            if (f.health > 0 and touching) {
                if (p.body.rise < -2 and over > t.height * 0.45) {
                    // Jumped on.
                    p.body.rise = 9;
                    p.body.ground = null;
                    p.air_jumps = 1;
                    try g.strikeFoe(f, 1, .zero);
                } else if (f.state == .charge or f.kind == .nopal) try g.hurt(f.position, if (f.kind == .bull) 13 else 8);
            }
        }
        if (f.health <= 0) {
            const middle = f.position.add(.init(0, t.height * 0.5, 0));
            try g.burst(middle, if (f.kind == .bull) 160 else 60, &sweets, if (f.kind == .bull) 7 else 4.5, f.position.y);
            for (0..t.coins) |k| {
                const a = std.math.tau * @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(t.coins)) + random.float(f32);
                try g.coins.append(g.gpa, .{ .position = middle, .velocity = .init(1.6 * @cos(a), 5, 1.6 * @sin(a)), .floor = f.position.y });
            }
            g.play(.burst, 1, f.position);
            g.foes_beaten += 1;
            if (f.kind == .bull) g.bull_beaten = true;
            if (f.body) |b| b.deinit(&g.world);
            _ = g.foes.orderedRemove(i);
            continue;
        }
        i += 1;
    }
}

fn strikeFoe(g: *Game, f: *Foe, harm: i32, direction: Vec3) !void {
    f.health -= harm;
    f.flash = 1;
    f.push = direction.scale(if (f.kind == .bull) 2 else 9);
    if (f.kind == .burro) {
        f.state = .rest;
        f.timer = 0.5;
    }
    g.freeze = 0.05;
    g.shake = @max(g.shake, 0.25);
    g.play(.hit, 0.9, f.position);
    try g.burst(f.position.add(.init(0, 1, 0)), 14, &sweets, 3, f.position.y);
}

fn moveTunas(g: *Game) !void {
    const p = &g.player;
    const chest = p.body.feet().add(.init(0, 0.95, 0));
    var i: usize = 0;
    while (i < g.tunas.items.len) {
        const t = &g.tunas.items[i];
        const motion = t.velocity.scale(step);
        t.age += step;
        t.velocity.y -= 6 * step;
        var gone = t.age > 4 or t.position.y < -1;
        if (try g.world.castRay(.{ .origin = t.position, .direction = motion }, 1, .{ .layers = wall_layer }) != null) gone = true;
        t.position = t.position.add(motion);
        const d = t.position.sub(chest);
        // The guitar bats them away.
        if (p.strike) |s| if (s > 0.05 and s < 0.32 and d.length() < 1.9 and ahead(p.facing).dot(d) > 0) {
            gone = true;
            g.play(.hit, 0.6, null);
        };
        if (!gone and @abs(d.y) < 0.95 and std.math.hypot(d.x, d.z) < 0.45) {
            gone = true;
            try g.hurt(t.position.sub(t.velocity), 6);
        }
        if (gone) {
            try g.burst(t.position, 8, &.{ hex(0xc2185b), hex(0x7cb342) }, 2, 0);
            _ = g.tunas.swapRemove(i);
        } else i += 1;
    }
}

fn alpha(g: *const Game) f32 {
    return std.math.clamp(g.behind / step, 0, 1);
}

fn heroFeet(g: *const Game) Vec3 {
    return g.player.before.lerp(g.player.body.feet(), g.alpha());
}

fn moveCamera(g: *Game, seconds: f32) !void {
    const feet = g.heroFeet();
    if (g.phase == .title or g.phase == .won) {
        // Goes round the dancer.
        const a = g.player.facing + 0.75 * @sin(g.time * 0.22);
        const target = feet.add(.init(0, 1.35, 0));
        g.eye_target = target;
        const side = ahead(a);
        const height: f32 = if (g.phase == .title) 0.15 else 0.5;
        g.camera = .{ .position = target.add(side.scale(3.6)).add(.init(0, height, 0)), .target = target.add(.init(0, 0.35, 0)), .fov_y = 0.9, .far = 700 };
        return;
    }
    // Follows a little late, above all up and down.
    const wanted = feet.add(.init(0, 1.45, 0));
    const quick = 1 - @exp(-18 * seconds);
    const slow = 1 - @exp(-9 * seconds);
    g.eye_target = .init(
        std.math.lerp(g.eye_target.x, wanted.x, quick),
        std.math.lerp(g.eye_target.y, wanted.y, slow),
        std.math.lerp(g.eye_target.z, wanted.z, quick),
    );
    const filter: physics.Filter = .{ .layers = wall_layer };
    const roofed = try g.world.castRay(.{ .origin = feet.add(.init(0, 1.2, 0)), .direction = .init(0, 1, 0) }, 6, filter) != null;
    const far: f32 = if (roofed) 3.9 else 6;
    const back = ahead(g.yaw).scale(-@cos(g.pitch)).add(.init(0, -@sin(g.pitch), 0));
    const hit = try g.world.castShape(.{ .sphere = .{ .radius = 0.22 } }, .{ .position = g.eye_target }, back.scale(far), filter);
    const room = if (hit) |h| @max(0.6, h.t * far) else far;
    // In at once, so that no wall is in the way, and out slowly.
    g.distance = if (room < g.distance) room else std.math.lerp(g.distance, room, 1 - @exp(-4 * seconds));
    const s = g.shake * g.shake * 0.25;
    const jolt: Vec3 = .init(s * @sin(g.time * 71), s * @sin(g.time * 83), s * @sin(g.time * 97));
    g.camera = .{ .position = g.eye_target.add(back.scale(g.distance)).add(jolt), .target = g.eye_target.add(jolt.scale(0.5)), .fov_y = 0.98, .far = 700 };
}

/// What to draw. Valid until the next call.
pub fn draw(g: *Game, width: u32, height: u32, scale: f32) !zenity.Scene {
    g.instances.clearRetainingCapacity();
    g.lights.clearRetainingCapacity();
    const list = &g.instances;
    const gpa = g.gpa;
    for (g.city.pieces) |*q| try list.append(gpa, .{ .mesh = &q.mesh, .material = g.surfaces.getPtr(q.surface), .color = if (q.surface == .glow) .splat(1.7) else .one });
    try g.lights.appendSlice(gpa, g.city.lights);
    try g.drawHero();
    for (g.folk.items) |*folk| try g.drawFolk(folk);
    for (g.foes.items) |*f| try g.drawFoe(f);

    const view = g.camera.position;
    for (g.coins.items, 0..) |c, i| {
        if (c.taken or c.position.distance(view) > 90) continue;
        const n: f32 = @floatFromInt(i);
        try list.append(gpa, .{ .mesh = &g.coin, .material = &g.gold, .transform = .{
            .translation = c.position.add(.init(0, 0.08 * @sin(g.time * 2.5 + n), 0)),
            .rotation = geo.rotY(g.time * 2.6 + n * 0.5),
        } });
    }
    for (g.treats.items) |c| {
        if (c.taken) continue;
        try list.append(gpa, .{ .mesh = &g.bread, .material = &g.plain, .transform = .{ .translation = c.position.add(.init(0, 0.05 * @sin(g.time * 2), 0)), .rotation = geo.rotY(g.time) } });
    }
    if (!g.shovel_found) try list.append(gpa, .{
        .mesh = &g.shovel,
        .material = &g.gold,
        .transform = .{
            .translation = g.city.shovel.add(.init(0, 0.06 * @sin(g.time * 2.2), 0)),
            .rotation = geo.rotY(g.time * 0.8).mul(geo.rotZ(0.4)),
        },
    });
    for (g.tunas.items) |t| try list.append(gpa, .{ .mesh = g.parts.getPtr(.tuna), .material = &g.plain, .transform = .{ .translation = t.position, .rotation = geo.rotX(t.age * 11) } });
    for (g.bits.items) |b| {
        const s = b.size * @min(1, (b.life - b.age) * 5);
        try list.append(gpa, .{ .mesh = &g.cube, .material = &g.plain, .color = b.color, .transform = .{
            .translation = b.position,
            .rotation = .fromAxisAngle(.init(@sin(b.spin * 9), 1, @cos(b.spin * 7)), b.age * b.spin),
            .scale = .init(s * 1.6, s * 0.35, s),
        } });
    }
    for (g.city.doors) |d| {
        const ease = d.open * d.open * (3 - 2 * d.open);
        const leaf = d.hinge.turned(geo.rotY(ease * 1.75)).at(.init(d.width / 2, d.height / 2, 0));
        try list.append(gpa, .{ .mesh = &g.cube, .material = g.surfaces.getPtr(.wood), .color = d.color, .transform = .{ .translation = leaf.p, .rotation = leaf.q, .scale = .init(d.width - 0.04, d.height, 0.08) } });
        const knob = leaf.at(.init(d.width * 0.38, -0.1, 0.06));
        try list.append(gpa, .{ .mesh = &g.cube, .material = &g.gold, .transform = .{ .translation = knob.p, .rotation = knob.q, .scale = .init(0.06, 0.16, 0.06) } });
    }
    try g.drawGarlands();
    try g.drawArch();

    g.rects.clearRetainingCapacity();
    try hud.draw(g, @floatFromInt(width), @floatFromInt(height), scale);

    const t = g.theme();
    const centre = g.eye_target;
    return .{
        .camera = g.camera,
        .light = .{ .direction = t.to_sun.negate(), .color = t.sun, .shadow = .{ .center = .init(centre.x, 0, centre.z), .size = 130, .cascades = 2 } },
        .shadow_map_size = 2048,
        .point_lights = g.lights.items,
        .ambient = t.ambient,
        .ambient_ground = t.ambient_ground,
        .background = t.haze,
        .surroundings = .{ .map = &g.city.sky, .lights = false },
        .fog = .{ .color = t.haze, .density = t.fog },
        .finish = .{ .exposure = t.exposure, .bloom = 0.07, .saturation = 1.08, .vignette = 0.18 },
        .antialias = true,
        .instances = list.items,
        .overlay = g.rects.items,
    };
}

fn cycleKind(kind: calaca.Kind, step_by: i8) calaca.Kind {
    const n = std.enums.values(calaca.Kind).len;
    const i = @as(isize, @intCast(@intFromEnum(kind))) + step_by;
    return @enumFromInt(@as(u8, @intCast(@mod(i, @as(isize, @intCast(n))))));
}

pub fn missionDone(g: *const Game) bool {
    const t = g.theme();
    return g.purse >= t.goal and g.bull_beaten and (!t.visit_church or g.church_visited) and (!t.shovel or g.shovel_found);
}

fn spawnFolk(g: *Game) !void {
    const kinds = [_]calaca.Kind{ .catrina, .ranchero, .nina, .charro, .catrina, .ranchero, .nina, .charro, .ranchero, .catrina };
    var placed: usize = 0;
    for (g.city.streets, 0..) |street, i| {
        if (placed >= kinds.len) break;
        if (i % 2 != 1) continue;
        if (street.distance(g.city.start) < 8 or street.distance(g.city.arch) < 6) continue;
        const kind = kinds[placed];
        try g.folk.append(g.gpa, .{
            .kind = kind,
            .body = try .init(&g.world, .{ .feet = street, .radius = 0.28, .height = 1.65, .layers = 2, .touches = wall_layer }),
            .position = street,
            .before = street,
            .home = street,
            .aim = street,
            .facing = g.prng.random().float(f32) * std.math.tau,
        });
        placed += 1;
    }
}

fn moveFolk(g: *Game) !void {
    const random = g.prng.random();
    for (g.folk.items) |*folk| {
        folk.before = folk.position;
        folk.timer -= step;
        if (folk.timer <= 0) {
            const a = random.float(f32) * std.math.tau;
            folk.aim = folk.home.add(.init(4 * @cos(a), 0, 4 * @sin(a)));
            folk.timer = 2.2 + 2 * random.float(f32);
        }
        const d = folk.aim.sub(folk.position);
        var walk: Vec3 = .zero;
        if (d.length() > 0.5) {
            walk = Vec3.init(d.x, 0, d.z).normalize().scale(1.5);
            folk.facing = turnTowards(folk.facing, headingOf(walk), 0.12);
        }
        try g.walkBody(&folk.body, walk);
        folk.position = folk.body.feet();
        const moved = folk.position.sub(folk.before).length();
        folk.phase += moved * 4.2;
        const pose = if (moved > 0.01) calaca.stride(folk.phase, 0.15) else calaca.idle(g.time + folk.home.x);
        folk.pose = folk.pose.mix(pose, 0.22);
    }
}

fn drawHero(g: *Game) !void {
    const p = &g.player;
    // Flickers while nothing can hurt it.
    if (p.dead == null and p.safe > 0 and p.stagger == 0 and @mod(g.time, 0.16) < 0.06) return;
    // Out of the way of a camera that is very close.
    if (g.distance < 1.0 and g.phase == .playing) return;
    const tint: Vec3 = if (p.stagger > 0) .init(1.8, 0.7, 0.7) else calaca.look(g.character).tint;
    try g.drawBones(g.heroFeet(), p.facing, p.pose, p.dead, g.character, true, tint);
}

fn drawFolk(g: *Game, folk: *const Folk) !void {
    const at = folk.before.lerp(folk.position, g.alpha());
    if (at.distance(g.camera.position) > 80) return;
    try g.drawBones(at, folk.facing, folk.pose, null, folk.kind, false, calaca.look(folk.kind).tint);
}

fn skin(g: *Game, part: calaca.Part) *Material {
    return switch (part) {
        .hat, .catrina_hat, .ranchero_hat => &g.felt,
        .foot => &g.leather,
        .dress, .poncho, .bow => &g.cloth,
        .guitar => g.surfaces.getPtr(.wood),
        else => &g.bone,
    };
}

fn drawBones(g: *Game, feet: Vec3, facing: f32, pose: calaca.Pose, dead: ?f32, kind: calaca.Kind, guitar: bool, tint: Vec3) !void {
    const root: Frame = .{ .p = feet, .q = geo.rotY(facing) };
    const placed = calaca.place(root, pose);
    for (placed, 0..) |b, i| {
        if (!guitar and b.part == .guitar) continue;
        if (kind != .charro and b.part == .hat) continue;
        const f = if (dead) |t| calaca.scatter(b.frame, i, t, feet.y) else b.frame;
        var transform = f.transform();
        if (b.mirrored) transform.scale.x = -1;
        const lit = b.part == .eyes;
        try g.instances.append(g.gpa, .{
            .mesh = g.bones.getPtr(b.part),
            .material = if (lit) &g.glow else g.skin(b.part),
            .color = if (lit) .init(4, 1.7, 0.3) else tint,
            .transform = transform,
        });
    }
    if (dead != null) return;
    const head = placed[2].frame;
    const hips = placed[0].frame;
    const chest = placed[1].frame;
    switch (kind) {
        .charro => {},
        .catrina => {
            try g.instances.append(g.gpa, .{ .mesh = g.bones.getPtr(.catrina_hat), .material = &g.felt, .color = tint, .transform = head.at(.init(0, 0.32, 0.02)).transform() });
            try g.instances.append(g.gpa, .{ .mesh = g.bones.getPtr(.dress), .material = &g.cloth, .color = tint, .transform = hips.transform() });
        },
        .ranchero => {
            try g.instances.append(g.gpa, .{ .mesh = g.bones.getPtr(.ranchero_hat), .material = &g.felt, .color = tint, .transform = head.at(.init(0, 0.32, 0.02)).transform() });
            try g.instances.append(g.gpa, .{ .mesh = g.bones.getPtr(.poncho), .material = &g.cloth, .color = tint, .transform = chest.transform() });
        },
        .nina => try g.instances.append(g.gpa, .{ .mesh = g.bones.getPtr(.bow), .material = &g.cloth, .color = tint, .transform = head.transform() }),
    }
}

fn drawFoe(g: *Game, f: *const Foe) !void {
    const at = f.before.lerp(f.position, g.alpha());
    if (at.distance(g.camera.position) > 100) return;
    const color: Vec3 = .splat(1 + 2 * f.flash);
    const parts = &g.parts;
    const list = &g.instances;
    var root: Frame = .{ .p = at, .q = geo.rotY(f.facing) };
    if (f.kind == .nopal) {
        const ready: f32 = if (f.state == .windup) 1 - f.timer / 0.5 else 0;
        const sway = 0.06 * @sin(g.time * 2.3 + at.x) + 0.12 * f.flash * @sin(g.time * 40);
        root = root.turned(geo.rotZ(sway)).turned(geo.rotX(0.22 * ready));
        var transform = root.transform();
        transform.scale = .init(1 + 0.08 * ready, 1 - 0.1 * ready, 1 + 0.08 * ready);
        return list.append(g.gpa, .{ .mesh = parts.getPtr(.nopal), .material = &g.plain, .color = color, .transform = transform });
    }
    const bull = f.kind == .bull;
    const size: f32 = if (bull) 1 else 1.05;
    const tall: f32 = if (bull) 1.2 else 0.66;
    const s = @sin(f.phase);
    const still = f.position.sub(f.before).length() < 0.004;
    const swing: f32 = if (still) 0 else if (f.state == .charge) 1 else 0.55;
    var lean: f32 = 0;
    var lift: f32 = if (still) 0 else 0.06 * @abs(s);
    switch (f.state) {
        // Gathers itself, and shakes.
        .windup => {
            lean = 0.18;
            lift = -0.05 + 0.02 * @sin(g.time * 50);
        },
        .charge => lean = -0.2,
        .rest => lift = -0.04 + 0.02 * @sin(g.time * 9),
        else => {},
    }
    const body = root.at(.init(0, (tall + lift) * size, 0)).turned(geo.rotX(lean)).turned(geo.rotZ(0.1 * f.flash * @sin(g.time * 40)));
    const Placed = struct { part: foes_mod.Part, frame: Frame };
    var placed: [6]Placed = undefined;
    placed[0] = .{ .part = if (bull) .bull_body else .burro_body, .frame = body };
    const dizzy: f32 = if (bull and f.state == .rest and f.timer > 0.9) 0.35 * @sin(g.time * 7) else 0;
    placed[1] = if (bull)
        .{ .part = .bull_head, .frame = body.at(.init(0, 0.25, -0.95)).turned(geo.rotX(if (f.state == .charge or f.state == .windup) -0.35 else 0.05 * s)).turned(geo.rotZ(dizzy)) }
    else
        .{ .part = .burro_head, .frame = body.at(.init(0, 0.12, -0.36)).turned(geo.rotX(0.1 * s - lean)) };
    var n: usize = 2;
    for ([_]f32{ -1, 1 }) |x| for ([_]f32{ -1, 1 }) |z| {
        const place: Vec3 = if (bull) .init(x * 0.4, -0.55, z * 0.65) else .init(x * 0.14, -0.2, z * 0.3);
        placed[n] = .{ .part = if (bull) .bull_leg else .burro_leg, .frame = body.at(place).turned(geo.rotX(swing * s * x * z - lean)) };
        n += 1;
    };
    for (placed) |q| {
        var transform = q.frame.transform();
        transform.scale = .splat(size);
        try list.append(g.gpa, .{ .mesh = parts.getPtr(q.part), .material = &g.plain, .color = color, .transform = transform });
    }
}

fn drawGarlands(g: *Game) !void {
    const colors = [_]Vec3{ hex(0xe0218a), hex(0xf5b518), hex(0x12a4c0), hex(0x7a35b0), hex(0xf2611c), hex(0x4caf2f) };
    for (g.city.garlands, 0..) |s, k| {
        if (s.from.lerp(s.to, 0.5).distance(g.camera.position) > 75) continue;
        const along = s.to.sub(s.from);
        const count = 13;
        const across = along.normalize();
        const base: Quat = .fromAxes(across, .init(0, 1, 0), across.cross(.init(0, 1, 0)));
        for (0..count) |i| {
            const t = (@as(f32, @floatFromInt(i)) + 0.5) / count;
            const sag = 0.75 * 4 * t * (1 - t);
            const wind = 0.28 * @sin(g.time * 1.9 + @as(f32, @floatFromInt(k)) * 1.3 + t * 5) + 0.1 * @sin(g.time * 5.3 + t * 17);
            const string = s.from.add(along.scale(t)).sub(.init(0, sag, 0));
            const q = base.mul(geo.rotX(wind));
            try g.instances.append(g.gpa, .{ .mesh = &g.flag, .material = &g.paper, .color = colors[(i + s.first_color) % colors.len], .transform = .{
                .translation = string.add(q.rotate(.init(0, -0.3, 0))),
                .rotation = q,
                .scale = .init(0.56, 0.6, 1),
            } });
        }
    }
}

fn drawArch(g: *Game) !void {
    // At the end it would hide the dancer.
    if (!g.arch_open or g.phase == .won) return;
    const at = g.city.arch;
    const grow = @sqrt(@min(1, g.arch_age));
    for (0..4) |i| {
        const n: f32 = @floatFromInt(i);
        const r = (1.45 - 0.3 * n) * grow;
        try g.instances.append(g.gpa, .{ .mesh = &g.disc, .material = &g.swirl, .color = ([_]Vec3{ .init(1.6, 0.5, 0.05), .init(1.8, 0.2, 0.9), .init(0.9, 0.4, 1.8), .init(2, 1.6, 0.6) })[i], .transform = .{
            .translation = at.add(.init(0, 1.85, 0.02 * n)),
            .rotation = geo.rotX(std.math.pi / 2.0).mul(geo.rotY(g.time * (0.8 + 0.5 * n) * (if (i % 2 == 0) @as(f32, 1) else -1))),
            .scale = .init(r, 1, r * 1.2),
        } });
    }
    // Seen from everywhere.
    for ([_]f32{ 0.5, 1.1 }) |r| try g.instances.append(g.gpa, .{ .mesh = &g.column, .material = &g.beam, .color = .init(1.6, 0.75, 0.15), .transform = .{
        .translation = at.add(.init(0, 32, 0)),
        .scale = .init(r + 0.08 * @sin(g.time * 3), 64, r + 0.08 * @sin(g.time * 3)),
    } });
    try g.lights.append(g.gpa, .{ .position = at.add(.init(0, 2, 0.8)), .color = .init(9, 4, 2.5), .range = 13 });
}

fn coinMesh(gpa: Allocator) !zenity.Mesh {
    var b: geo.Builder = .{ .gpa = gpa };
    const flat: Frame = .{ .q = geo.rotX(std.math.pi / 2.0) };
    const pale = hex(0xffd65a);
    try b.take(flat, try zenity.shapes.cylinder(gpa, .{ .top_radius = 0.27, .bottom_radius = 0.27, .height = 0.045, .segments = 24 }), .zero, .one, hex(0xe8a51c));
    try b.take(flat, try zenity.shapes.torus(gpa, .{ .radius = 0.275, .tube_radius = 0.035, .segments = 24, .tube_segments = 8 }), .zero, .one, pale);
    // A little skull on both sides.
    for ([_]f32{ -1, 1 }) |s| {
        const z = s * 0.024;
        try b.take(.{}, try zenity.shapes.sphere(gpa, .{ .radius = 1, .segments = 14, .rings = 8 }), .init(0, 0.03, z), .init(0.125, 0.12, 0.02), pale);
        try b.box(.{}, .init(0, -0.09, z), .init(0.06, 0.045, 0.014), pale);
        for ([_]f32{ -1, 1 }) |x| try b.take(.{}, try zenity.shapes.sphere(gpa, .{ .radius = 1, .segments = 10, .rings = 6 }), .init(x * 0.05, 0.025, s * 0.042), .init(0.03, 0.035, 0.008), hex(0x6b3a08));
    }
    return b.finish();
}

/// The mayor's precious shovel: a gold blade on a dark handle.
fn shovelMesh(gpa: Allocator) !zenity.Mesh {
    var b: geo.Builder = .{ .gpa = gpa };
    const wood = hex(0x5a3820);
    try b.take(.{}, try zenity.shapes.cylinder(gpa, .{ .top_radius = 0.025, .bottom_radius = 0.025, .height = 0.72, .segments = 8 }), .init(0, 0.36, 0), .one, wood);
    try b.take(.{}, try zenity.shapes.torus(gpa, .{ .radius = 0.07, .tube_radius = 0.016, .segments = 12, .tube_segments = 6 }), .init(0, 0.74, 0), .one, wood);
    try b.box(.{}, .init(0, 0.08, 0), .init(0.11, 0.14, 0.02), hex(0xe8eef4));
    try b.box(.{}, .init(0, -0.04, 0), .init(0.13, 0.05, 0.018), hex(0xffd24a));
    return b.finish();
}

/// Pan de muerto.
fn breadMesh(gpa: Allocator) !zenity.Mesh {
    var b: geo.Builder = .{ .gpa = gpa };
    const crust = hex(0xc9833a);
    const ball = struct {
        fn ball(to: *geo.Builder, p: Vec3, s: Vec3, c: Vec3) !void {
            try to.take(.{}, try zenity.shapes.sphere(to.gpa, .{ .radius = 1, .segments = 16, .rings = 10 }), p, s, c);
        }
    }.ball;
    try ball(&b, .zero, .init(0.26, 0.15, 0.26), crust);
    try ball(&b, .init(0, 0.15, 0), .splat(0.06), hex(0xe0a55a));
    for (0..4) |i| {
        const a = std.math.pi / 2.0 * @as(f32, @floatFromInt(i));
        for ([_]f32{ 0.09, 0.15, 0.21 }) |r| try ball(&b, .init(r * @cos(a), 0.155 - r * r * 1.9, r * @sin(a)), .init(0.042, 0.03, 0.042), hex(0xe0a55a));
    }
    for (0..40) |i| {
        // Sugar.
        const a = @as(f32, @floatFromInt(i)) * 2.4;
        const r = 0.24 * @sqrt(@as(f32, @floatFromInt(i)) / 40);
        try b.box(.{}, .init(r * @cos(a), 0.153 * @sqrt(1 - r * r / 0.0676), r * @sin(a)), .splat(0.006), .one);
    }
    return b.finish();
}

test {
    _ = City;
    _ = sounds_mod;
}

const testing = std.testing;

/// The arena stands in for the page, which frees everything at once.
fn started(arena: *std.heap.ArenaAllocator, index: usize) !*Game {
    const g = try arena.allocator().create(Game);
    try g.init(arena.allocator(), index);
    try g.update(step, .{ .confirm = true }, null);
    return g;
}

test "walks, runs, and jumps twice but not three times" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const g = try started(&arena, 0);
    g.foes.clearRetainingCapacity();
    const from = g.player.body.feet();
    for (0..30) |_| try g.update(step, .{ .move = .{ 0, 1 } }, null);
    const walked = g.player.body.feet().distance(from);
    try testing.expect(walked > 1.2);
    for (0..30) |_| try g.update(step, .{ .move = .{ 0, 1 }, .run = true }, null);
    try testing.expect(g.player.body.feet().distance(from) - walked > walked * 1.2);
    for (0..40) |_| try g.update(step, .{}, null);
    var highest: f32 = 0;
    for (0..80) |i| {
        try g.update(step, .{ .jump = i % 18 == 0 and i < 40, .jump_held = true }, null);
        highest = @max(highest, g.player.body.feet().y);
    }
    try testing.expect(highest > 2 and highest < 3.4);
    try testing.expect(g.player.body.ground != null);
}

test "every house can be entered through its door" {
    for (0..cities.all.len) |index| {
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        const g = try started(&arena, index);
        g.foes.clearRetainingCapacity();
        for (g.city.doors) |*d| {
            const inwards = d.hinge.q.rotate(.init(0, 0, -1));
            g.player.body.deinit(&g.world);
            g.player.body = try .init(&g.world, .{ .feet = d.center.sub(inwards.scale(2)).sub(.init(0, 0.9, 0)), .height = 1.7, .layers = 2, .touches = wall_layer });
            g.yaw = headingOf(inwards);
            for (0..55) |_| try g.update(step, .{ .move = .{ 0, 1 } }, null);
            try testing.expect(g.player.body.feet().sub(d.center).dot(inwards) > 1);
            try testing.expect(d.open > 0.5);
        }
    }
}

test "roofs can be reached by the stairs" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const g = try started(&arena, 0);
    g.foes.clearRetainingCapacity();
    // The house in the middle of the row at the bottom: its stairs start on its right and go north.
    const map = g.theme().map;
    const z = map.len - 1;
    const x = std.mem.indexOfScalar(u8, map[z], 'S').?;
    const middle: Vec3 = .init((@as(f32, @floatFromInt(x)) + 0.5) * City.cell - g.city.half[0], 0, (@as(f32, @floatFromInt(z)) + 0.5) * City.cell - g.city.half[1]);
    // It faces north, so right is west, and the way up is south.
    g.player.body.deinit(&g.world);
    g.player.body = try .init(&g.world, .{ .feet = middle.add(.init(-3.2, 0.2, -5.2)), .height = 1.7, .layers = 2, .touches = wall_layer });
    g.yaw = std.math.pi;
    for (0..150) |_| try g.update(step, .{ .move = .{ 0, 1 } }, null);
    try testing.expectApproxEqAbs(3.9, g.player.body.feet().y, 0.1);
    // Left, onto the roof itself.
    for (0..60) |_| try g.update(step, .{ .move = .{ -1, 0 } }, null);
    try testing.expectApproxEqAbs(3.9, g.player.body.feet().y, 0.1);
    try testing.expect(g.player.body.feet().x > middle.x - 1.9);
}

test "a guitar breaks piñatas, coins open the arch, and the arch leads on" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const g = try started(&arena, 0);
    const before = g.foes.items.len;
    const f = &g.foes.items[0];
    try testing.expectEqual(.burro, f.kind);
    const body = &f.body.?;
    body.position = g.player.body.position.add(ahead(g.player.facing).scale(1.2)).sub(.init(0, 0.2, 0));
    f.position = body.feet();
    for (0..900) |i| {
        try g.update(step, .{ .attack = i % 30 == 0 }, null);
        g.player.safe = 1;
        if (g.foes.items.len < before) break;
    }
    try testing.expectEqual(before - 1, g.foes.items.len);
    g.foes.clearRetainingCapacity();
    g.purse = g.theme().goal;
    g.bull_beaten = true;
    g.shovel_found = true;
    for (0..10) |_| try g.update(step, .{}, null);
    try testing.expect(g.arch_open);
    g.player.body.position = g.city.arch.add(.init(0, 0.9, 0));
    for (0..150) |_| try g.update(step, .{}, null);
    try testing.expectEqual(1, g.wanted);
    try g.enter(g.wanted.?);
    try testing.expectEqualStrings("Oaxaca", g.theme().name);
    // And stays there.
    for (0..120) |_| try g.update(step, .{}, null);
    try testing.expect(g.phase == .playing and g.wanted == null and g.purse == 0);
}

test "bones fall apart after five hits, and come together again" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const g = try started(&arena, 0);
    for (0..max_health) |_| {
        g.player.safe = 0;
        try g.hurt(g.player.before.add(.init(1, 0, 0)), 5);
    }
    try testing.expect(g.player.dead != null);
    for (0..200) |_| try g.update(step, .{}, null);
    try testing.expect(g.player.dead == null and g.player.health == max_health);
}

fn hitEveryKey(index: usize) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const g = try started(&arena, index);
    var prng: std.Random.DefaultPrng = .init(index);
    const random = prng.random();
    var c: Controls = .{};
    for (0..5000) |i| {
        if (i % 40 == 0) c.move = .{ random.float(f32) * 2 - 1, 1 };
        c.look = .{ 0.06 * (random.float(f32) - 0.5), 0 };
        c.run = random.float(f32) < 0.8;
        c.jump = random.float(f32) < 0.04;
        c.jump_held = random.boolean();
        c.attack = random.float(f32) < 0.05;
        try g.update(step, c, null);
        const at = g.player.body.feet();
        try testing.expect(at.isFinite() and at.y > -1);
        try testing.expect(@abs(at.x) < g.city.half[0] and @abs(at.z) < g.city.half[1]);
        if (i % 100 == 0) {
            const scene = try g.draw(640, 360, 1);
            try scene.validateLighting();
            for (scene.instances) |instance| try instance.validate();
            for (scene.overlay) |r| try r.validate();
        }
        if (g.wanted) |w| try g.enter(w);
    }
}

test "hitting every key for minutes breaks nothing in the first city" {
    try hitEveryKey(0);
}
test "hitting every key for minutes breaks nothing in the second city" {
    try hitEveryKey(1);
}
test "hitting every key for minutes breaks nothing in the third city" {
    try hitEveryKey(2);
}
test "hitting every key for minutes breaks nothing in the fourth city" {
    try hitEveryKey(3);
}
test "hitting every key for minutes breaks nothing in the fifth city" {
    try hitEveryKey(4);
}

test "the title chooses a skeleton, and pause sets the sound" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const g = try arena.allocator().create(Game);
    try g.init(arena.allocator(), 0);
    try testing.expectEqual(calaca.Kind.charro, g.character);
    try g.update(step, .{ .cycle = 1 }, null);
    try testing.expectEqual(calaca.Kind.catrina, g.character);
    try g.update(step, .{ .confirm = true }, null);
    try g.update(step, .{ .pause = true }, null);
    try testing.expectEqual(Phase.paused, g.phase);
    try g.update(step, .{ .volume_nudge = -1 }, null);
    try testing.expect(g.volume < 1);
    const bar = hud.volumeBar(1280, 720, 1);
    try g.update(step, .{ .click = true, .pointer = .{ bar[0] + bar[2], bar[1] + 4 }, .screen = .{ 1280, 720 } }, null);
    try testing.expectApproxEqAbs(1, g.volume, 0.02);
    try testing.expectEqual(Phase.paused, g.phase);
    try g.update(step, .{ .pause = true }, null);
    try testing.expectEqual(Phase.playing, g.phase);
}

test "the arch waits for the whole mission" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const g = try started(&arena, 1);
    g.foes.clearRetainingCapacity();
    g.purse = g.theme().goal;
    for (0..10) |_| try g.update(step, .{}, null);
    try testing.expect(!g.arch_open);
    g.bull_beaten = true;
    g.player.body.position = g.city.church_at.add(.init(0, 0.9, 0));
    for (0..10) |_| try g.update(step, .{}, null);
    try testing.expect(g.church_visited);
    try testing.expect(!g.arch_open);
    g.player.body.position = g.city.shovel.add(.init(0, 0.9, 0));
    for (0..10) |_| try g.update(step, .{}, null);
    try testing.expect(g.shovel_found);
    try testing.expect(g.arch_open);
}

test "tab opens the city map" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const g = try started(&arena, 0);
    try testing.expect(!g.show_map);
    try g.update(step, .{ .map = true }, null);
    try testing.expect(g.show_map);
    try g.update(step, .{ .map = true }, null);
    try testing.expect(!g.show_map);
    const scene = try g.draw(1280, 720, 1);
    try testing.expect(scene.overlay.len > 0);
}
