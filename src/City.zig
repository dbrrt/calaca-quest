//! Builds a city from its map: what it looks like, what is solid, and where everything is.

const std = @import("std");
const zenity = @import("zenity");
const geo = @import("geo.zig");
const cities = @import("cities.zig");
const Allocator = std.mem.Allocator;
const Vec3 = zenity.Vec3;
const Mesh = zenity.Mesh;
const Frame = geo.Frame;
const Builder = geo.Builder;
const hex = geo.hex;
const shapes = zenity.shapes;
const World = zenity.physics.World;

const City = @This();

/// Width of a lot in metres.
pub const cell: f32 = 9.0;
const storey: f32 = 3.9;
const wall_layer = 1;

/// How many lots wide the pieces are that the city is drawn in, so that what is out of view can be left out.
const piece = 3;

/// What parts of the city are made of. Each kind in each piece is one mesh.
pub const Surface = enum { plaster, cobble, paver, roof, wood, stone, talavera, plain, glow };
const Builders = std.EnumArray(Surface, Builder);
pub const Piece = struct { surface: Surface, mesh: Mesh };

pub const Door = struct { hinge: Frame, width: f32, height: f32, color: Vec3, center: Vec3, open: f32 = 0 };
pub const Garland = struct { from: Vec3, to: Vec3, first_color: u32 };
pub const FoeKind = enum { burro, nopal, bull };
pub const Spawn = struct { kind: FoeKind, position: Vec3 };

arena: std.heap.ArenaAllocator,
theme: *const cities.Theme,
pieces: []const Piece,
sky: zenity.Environment,
/// Lights that stay, the ones in houses included.
lights: []const zenity.PointLight,
doors: []Door,
garlands: []const Garland,
coins: []const Vec3,
treats: []const Vec3,
foes: []const Spawn,
/// Open lots where townsfolk can walk.
streets: []const Vec3,
start: Vec3,
arch: Vec3,
/// The middle of the church, or the start if a map has none.
church_at: Vec3,
/// The mayor's house, and the shovel inside it.
mayor: Vec3,
shovel: Vec3,
/// Half the size of the map.
half: [2]f32,

const Make = struct {
    /// Lives as long as the city.
    keep: Allocator,
    gpa: Allocator,
    b: *Builders,
    w: *World,
    theme: *const cities.Theme,
    random: std.Random,
    lights: std.ArrayList(zenity.PointLight) = .empty,
    doors: std.ArrayList(Door) = .empty,
    garlands: std.ArrayList(Garland) = .empty,
    coins: std.ArrayList(Vec3) = .empty,
    treats: std.ArrayList(Vec3) = .empty,
    foes: std.ArrayList(Spawn) = .empty,
    streets: std.ArrayList(Vec3) = .empty,

    fn box(m: *Make, s: Surface, f: Frame, center: Vec3, half: Vec3, color: Vec3) !void {
        try m.b.getPtr(s).box(f, center, half, color);
    }

    /// Something that nobody walks through.
    fn collider(m: *Make, f: Frame, center: Vec3, half: Vec3) !void {
        _ = try m.w.add(.{ .kind = .fixed, .shape = .{ .box = half }, .position = f.point(center), .rotation = f.q, .layers = wall_layer }, .{});
    }

    fn solid(m: *Make, s: Surface, f: Frame, center: Vec3, half: Vec3, color: Vec3) !void {
        try m.box(s, f, center, half, color);
        try m.collider(f, center, half);
    }

    fn add(m: *Make, s: Surface, f: Frame, mesh: Mesh, offset: Vec3, scale: Vec3, color: Vec3) !void {
        try m.b.getPtr(s).take(f, mesh, offset, scale, color);
    }

    fn ball(m: *Make, s: Surface, f: Frame, center: Vec3, scale: Vec3, color: Vec3) !void {
        try m.add(s, f, try shapes.sphere(m.gpa, .{ .radius = 1, .segments = 10, .rings = 7 }), center, scale, color);
    }

    fn pole(m: *Make, s: Surface, f: Frame, bottom: Vec3, height: f32, radius: f32, color: Vec3) !void {
        try m.add(s, f, try shapes.cylinder(m.gpa, .{ .top_radius = radius, .bottom_radius = radius, .height = height, .segments = 12 }), bottom.add(.init(0, height / 2, 0)), .one, color);
    }

    fn chance(m: *Make, share: f32) bool {
        return m.random.float(f32) < share;
    }

    fn pick(m: *Make, from: []const Vec3) Vec3 {
        return from[m.random.uintLessThan(usize, from.len)];
    }

    fn coin(m: *Make, f: Frame, p: Vec3) !void {
        try m.coins.append(m.keep, f.point(p));
    }

    fn light(m: *Make, position: Vec3, color: Vec3, range: f32) !void {
        try m.lights.append(m.keep, .{ .position = position, .color = color, .range = range });
    }
};

fn at(map: []const []const u8, x: isize, z: isize) u8 {
    if (z < 0 or z >= map.len) return ' ';
    const row = map[@intCast(z)];
    return if (x < 0 or x >= row.len) ' ' else row[@intCast(x)];
}

pub fn isOpen(c: u8) bool {
    return std.mem.indexOfScalar(u8, " #HSCc", c) == null;
}

fn isPlaza(c: u8) bool {
    return std.mem.indexOfScalar(u8, "PTKFAG", c) != null;
}

/// South, north, east and west. A front with quarter turn `i` faces that way.
const sides = [4]struct { x: isize, z: isize, turn: f32 }{
    .{ .x = 0, .z = 1, .turn = 0 },
    .{ .x = 0, .z = -1, .turn = std.math.pi },
    .{ .x = 1, .z = 0, .turn = std.math.pi / 2.0 },
    .{ .x = -1, .z = 0, .turn = -std.math.pi / 2.0 },
};

/// Fills `w`, which must be empty, with everything solid.
pub fn init(gpa: Allocator, w: *World, theme: *const cities.Theme, seed: u64) !City {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena.deinit();
    const keep = arena.allocator();
    const map = theme.map;
    const across = map[0].len / piece + 1;
    // The last one is for what is not on a lot.
    const builders = try keep.alloc(Builders, across * (map.len / piece + 1) + 1);
    for (builders) |*set| for (std.enums.values(Surface)) |s| set.set(s, .{ .gpa = keep, .tile = switch (s) {
        .plaster => 6,
        .cobble => 3.2,
        .paver => 4,
        .roof => 1.8,
        .wood => 1.4,
        .stone => 2.6,
        .talavera => 1.4,
        .plain, .glow => 1,
    } });
    var prng: std.Random.DefaultPrng = .init(seed);
    var m: Make = .{ .keep = keep, .gpa = keep, .b = &builders[builders.len - 1], .w = w, .theme = theme, .random = prng.random() };

    const columns: f32 = @floatFromInt(map[0].len);
    const rows: f32 = @floatFromInt(map.len);
    const half: [2]f32 = .{ columns * cell / 2, rows * cell / 2 };
    var start: Vec3 = .zero;
    var arch: Vec3 = .zero;
    var church_at: Vec3 = .zero;
    var has_church = false;
    var mayor: Vec3 = .zero;
    var shovel: Vec3 = .zero;
    var has_mayor = false;

    const ground: Frame = .{};
    try m.box(.cobble, ground, .init(0, -0.5, 0), .init(half[0], 0.5, half[1]), hex(0xb9a894));
    try m.collider(ground, .init(0, -1, 0), .init(half[0] + 5, 1, half[1] + 5));
    // Nobody leaves over the roofs.
    for ([_]f32{ -1, 1 }) |s| {
        try m.collider(ground, .init(s * (half[0] + 0.5), 20, 0), .init(0.5, 20, half[1] + 1));
        try m.collider(ground, .init(0, 20, s * (half[1] + 0.5)), .init(half[0] + 1, 20, 0.5));
    }

    for (map, 0..) |row, zi| for (row, 0..) |c, xi| {
        const x: isize = @intCast(xi);
        const z: isize = @intCast(zi);
        m.b = &builders[zi / piece * across + xi / piece];
        const middle: Vec3 = .init((@as(f32, @floatFromInt(xi)) + 0.5) * cell - half[0], 0, (@as(f32, @floatFromInt(zi)) + 0.5) * cell - half[1]);
        var f: Frame = .{ .p = middle };
        var around: [4]bool = undefined;
        for (&around, sides) |*o, s| o.* = isOpen(at(map, x + s.x, z + s.z));
        if (isOpen(c)) {
            try street(&m, f, c, around);
            if (c == '.' or c == 'P' or c == 'o') try m.streets.append(keep, middle);
            switch (c) {
                '@' => start = middle,
                'A' => {
                    arch = middle;
                    try buildArch(&m, f);
                },
                'B' => try m.foes.append(keep, .{ .kind = .burro, .position = middle }),
                'N' => try m.foes.append(keep, .{ .kind = .nopal, .position = middle }),
                'G' => try m.foes.append(keep, .{ .kind = .bull, .position = middle }),
                'o' => {
                    const along: Vec3 = if (around[0] or around[1]) .init(0, 0, 1) else .init(1, 0, 0);
                    for ([_]f32{ -1.8, 0, 1.8 }) |d| try m.coin(f, along.scale(d).add(.init(0, 0.9, 0)));
                },
                'M' => try stall(&m, f),
                'T' => try tree(&m, f),
                'K' => try bandstand(&m, f),
                'F' => try fountain(&m, f),
                else => {},
            }
            continue;
        }
        if (c == 'C') {
            f.p = middle.add(.init(cell / 2.0, 0, cell / 2.0));
            church_at = f.p;
            has_church = true;
            try church(&m, f);
        }
        if (c == 'C' or c == 'c') continue;
        // The front is on the first side with a street.
        const front = for (around, 0..) |o, i| {
            if (o) break i;
        } else 0;
        f.q = geo.rotY(sides[front].turn);
        var shown: [4]bool = undefined;
        // From the map's sides to those of the house: front, back, right and left.
        for (&shown, sides) |*o, s| {
            const d = f.q.rotate(.init(@floatFromInt(s.x), 0, @floatFromInt(s.z)));
            o.* = isOpen(at(map, x + @as(isize, @intFromFloat(@round(d.x))), z + @as(isize, @intFromFloat(@round(d.z)))));
        }
        const mayor_house = c == 'H' and !has_mayor;
        if (mayor_house) {
            has_mayor = true;
            mayor = middle;
        }
        try house(&m, f, c, shown, mayor_house);
        if (mayor_house) shovel = f.point(.init(1.7, 1.05, -1.6));
    };
    m.b = &builders[builders.len - 1];
    try horizon(&m, half);

    var pieces: std.ArrayList(Piece) = .empty;
    for (std.enums.values(Surface)) |s| for (builders) |*set| {
        if (set.get(s).triangles.items.len > 0) try pieces.append(keep, .{ .surface = s, .mesh = try set.getPtr(s).finish() });
    };

    var out: City = .{
        .arena = undefined,
        .theme = theme,
        .pieces = pieces.items,
        .sky = try paintSky(keep, theme),
        .lights = m.lights.items,
        .doors = m.doors.items,
        .garlands = m.garlands.items,
        .coins = m.coins.items,
        .treats = m.treats.items,
        .foes = m.foes.items,
        .streets = m.streets.items,
        .start = start,
        .arch = arch,
        .church_at = if (has_church) church_at else start,
        .mayor = if (has_mayor) mayor else start,
        .shovel = if (has_mayor) shovel else start.add(.init(0, 1, 0)),
        .half = half,
    };
    out.arena = arena;
    return out;
}

pub fn deinit(c: *City) void {
    c.arena.deinit();
}

const orange = hex(0xff8a00);
const papel_height = 4.9;

/// Pavements, lamps, and paper flags from house to house.
fn street(m: *Make, f: Frame, c: u8, around: [4]bool) !void {
    const h: f32 = cell / 2.0;
    if (isPlaza(c)) try m.box(.paver, f, .init(0, 0, 0), .init(h, 0.02, h), hex(0xd8c3a5));
    for (sides, around) |s, o| {
        if (o) continue;
        const e = f.turned(geo.rotY(s.turn));
        try m.solid(.paver, e, .init(0, 0.06, h - 0.55), .init(h, 0.08, 0.55), hex(0xb8aa98));
    }
    // Along the street or across it.
    const across_x = !around[2] and !around[3];
    const across_z = !around[0] and !around[1];
    if (across_x or across_z) {
        const d: Vec3 = if (across_x) .init(h, papel_height, 0) else .init(0, papel_height, h);
        const count: usize = if (m.chance(0.75)) 2 else 1;
        for (0..count) |i| {
            const along: f32 = if (count == 2) (@as(f32, @floatFromInt(i)) - 0.5) * 4.4 else 0;
            const shift: Vec3 = if (across_x) .init(0, 0, along) else .init(along, 0, 0);
            try m.garlands.append(m.keep, .{ .from = f.point(d.mul(.init(-1, 1, -1)).add(shift)), .to = f.point(d.add(shift)), .first_color = m.random.int(u8) });
        }
    }
    if (std.mem.indexOfScalar(u8, "T", c) != null) for ([_]f32{ -1, 1 }) |s| try streetLamp(m, f.at(.init(s * 3.4, 0, s * 3.4)));
    if (m.theme.lamps > 0 and std.mem.indexOfScalar(u8, "PG", c) != null) {
        // Candles and petals on the plaza.
        for (0..5) |_| {
            const p: Vec3 = .init((m.random.float(f32) - 0.5) * 8, 0, (m.random.float(f32) - 0.5) * 8);
            try m.pole(.plain, f, p, 0.16, 0.045, hex(0xf5ead0));
            try m.ball(.glow, f, p.add(.init(0, 0.22, 0)), .init(0.03, 0.06, 0.03), hex(0xffb84a));
        }
    }
}

fn streetLamp(m: *Make, f: Frame) !void {
    const iron = hex(0x26302c);
    try m.pole(.plain, f, .zero, 0.5, 0.13, iron);
    try m.pole(.plain, f, .zero, 3.3, 0.055, iron);
    try m.collider(f, .init(0, 1.6, 0), .init(0.1, 1.6, 0.1));
    try m.box(.glow, f, .init(0, 3.5, 0), .init(0.13, 0.2, 0.13), if (m.theme.lamps > 0) hex(0xffcf7a) else hex(0x8a7f68));
    try m.add(.plain, f, try shapes.cone(m.gpa, .{ .radius = 0.28, .height = 0.25, .segments = 4 }), .init(0, 3.82, 0), .one, iron);
    if (m.theme.lamps > 0) try m.light(f.point(.init(0, 3.2, 0)), Vec3.init(9, 5.6, 2.6).scale(m.theme.lamps), 11);
}

/// A pot of marigolds.
fn flowers(m: *Make, f: Frame, p: Vec3, size: f32) !void {
    try m.add(.plain, f, try shapes.cylinder(m.gpa, .{ .top_radius = 0.2, .bottom_radius = 0.13, .height = 0.32, .segments = 10 }), p.add(.init(0, 0.16 * size, 0)), .splat(size), hex(0xb5532e));
    for (0..6) |i| {
        const a = std.math.tau * @as(f32, @floatFromInt(i)) / 6 + m.random.float(f32);
        const r = 0.13 * size;
        const bloom = p.add(.init(r * @cos(a), (0.38 + 0.12 * m.random.float(f32)) * size, r * @sin(a)));
        try m.ball(.plain, f, bloom, .splat(0.09 * size), if (i % 3 == 0) hex(0xffb300) else orange);
    }
}

const Entrance = enum { none, closed, open };

/// Doors, windows and mouldings on a wall that ends at z = 0 and is seen from +Z.
fn facade(m: *Make, f: Frame, half: f32, floors: u32, trim: Vec3, entrance: Entrance, door_x: f32) !void {
    const gap: f32 = if (entrance == .none) 0 else 0.85;
    // The painted strip along the bottom, with room for the door.
    for ([_][2]f32{ .{ -half, door_x - gap }, .{ door_x + gap, half } }) |r| {
        if (r[1] - r[0] > 0.05) try m.box(.plaster, f, .init((r[0] + r[1]) / 2, 0.45, 0), .init((r[1] - r[0]) / 2, 0.45, 0.04), trim.scale(0.8));
        if (gap == 0) break;
    }
    if (gap == 0) try m.box(.plaster, f, .init(half / 2, 0.45, 0), .init(half / 2, 0.45, 0.04), trim.scale(0.8));
    if (entrance != .none) {
        for ([_]f32{ -1, 1 }) |s| try m.box(.stone, f, .init(door_x + s * 0.95, 1.3, 0), .init(0.15, 1.3, 0.1), hex(0xd9c7a8));
        try m.box(.stone, f, .init(door_x, 2.72, 0), .init(1.1, 0.17, 0.12), hex(0xd9c7a8));
        if (entrance == .closed) {
            try m.box(.wood, f, .init(door_x, 1.27, 0), .init(0.8, 1.27, 0.05), hex(0x6b3f22));
            try m.box(.plain, f, .init(door_x, 1.27, 0.03), .init(0.015, 1.2, 0.04), hex(0x2a160a));
        } else {
            // Houses to enter have a lantern and flowers.
            try m.box(.glow, f, .init(door_x, 3.1, 0.2), .init(0.1, 0.14, 0.1), hex(0xffc25c));
            for ([_]f32{ -1, 1 }) |s| try flowers(m, f, .init(door_x + s * 1.45, 0.14, 0.4), 1.1);
            for (0..9) |i| {
                const t = @as(f32, @floatFromInt(i)) / 8 * 2 - 1;
                try m.ball(.plain, f, .init(door_x + t * 1.05, 2.95 + 0.22 * (1 - t * t), 0.14), .splat(0.12), if (i % 2 == 0) orange else hex(0xffb300));
            }
        }
    }
    for (0..floors) |level| {
        const y = storey * @as(f32, @floatFromInt(level));
        try m.box(.plaster, f, .init(0, y + storey - 0.08, 0), .init(half, 0.1, 0.12), trim);
        const places: []const f32 = if (level == 0 and entrance != .none) &.{ -0.68, 0.68 } else &.{ -0.62, 0, 0.62 };
        for (places) |share| {
            const x = share * half;
            if (level == 0 and entrance != .none and @abs(x - door_x) < 1.9) continue;
            try window(m, f.at(.init(x, y + (if (level == 0) @as(f32, 1.9) else 1.6), 0)), trim, level > 0);
        }
    }
}

fn window(m: *Make, f: Frame, trim: Vec3, balcony: bool) !void {
    const iron = hex(0x1d2322);
    const height: f32 = if (balcony) 1.05 else 0.75;
    try m.box(.plaster, f, .zero, .init(0.62, height + 0.13, 0.06), trim);
    if (m.chance(m.theme.lit)) {
        try m.box(.glow, f, .init(0, 0, 0.02), .init(0.48, height, 0.05), if (m.chance(0.5)) hex(0xffb347) else hex(0xffd27a));
    } else {
        try m.box(.plain, f, .init(0, 0, 0.02), .init(0.48, height, 0.05), hex(0x22333d));
    }
    try m.box(.wood, f, .init(0, 0, 0.03), .init(0.03, height, 0.06), hex(0x5a3a22));
    try m.box(.wood, f, .init(0, height * 0.3, 0.03), .init(0.48, 0.03, 0.06), hex(0x5a3a22));
    if (balcony) {
        const y = -height - 0.13;
        try m.box(.stone, f, .init(0, y, 0.3), .init(0.85, 0.06, 0.32), hex(0xd9c7a8));
        try m.box(.plain, f, .init(0, y + 0.85, 0.58), .init(0.82, 0.025, 0.025), iron);
        for (0..9) |i| try m.box(.plain, f, .init(-0.8 + 0.2 * @as(f32, @floatFromInt(i)), y + 0.45, 0.58), .init(0.012, 0.42, 0.012), iron);
        for ([_]f32{ -1, 1 }) |s| try m.box(.plain, f, .init(s * 0.81, y + 0.85, 0.3), .init(0.02, 0.025, 0.28), iron);
        if (m.chance(0.4)) try flowers(m, f, .init(0.5, y + 0.06, 0.38), 0.7);
    } else {
        for (0..5) |i| try m.box(.plain, f, .init(-0.4 + 0.2 * @as(f32, @floatFromInt(i)), 0, 0.12), .init(0.014, height, 0.014), iron);
        for ([_]f32{ -0.5, 0.5 }) |s| try m.box(.plain, f, .init(0, s * height, 0.12), .init(0.46, 0.014, 0.014), iron);
    }
}

/// `shown` tells which of its front, back, right and left face a street.
fn house(m: *Make, f: Frame, c: u8, shown: [4]bool, mayor: bool) !void {
    const h: f32 = cell / 2.0;
    const color = m.pick(m.theme.walls).scale(0.85 + 0.15 * m.random.float(f32));
    const trim = m.pick(m.theme.trims);
    const stairs = c == 'S';
    const inside = c == 'H';
    // Those with stairs leave a lane for them on their right.
    const right: f32 = if (stairs) 1.9 else h;
    const middle = (right - h) / 2;
    const width = (right + h) / 2;
    const floors: u32 = if (stairs) 1 else 1 + m.random.uintLessThan(u32, m.theme.floors + @intFromBool(m.theme.floors == 1));
    const top = storey * @as(f32, @floatFromInt(floors));
    const door_x: f32 = if (inside) 0 else (m.random.float(f32) - 0.5) * 1.2;

    if (inside) {
        try interior(m, f, color, mayor);
        if (floors > 1) try m.solid(.plaster, f, .init(0, (storey + top) / 2, 0), .init(h, (top - storey) / 2, h), color);
    } else {
        try m.solid(.plaster, f, .init(middle, top / 2, 0), .init(width, top / 2, h), color);
    }
    try facade(m, f.at(.init(middle, 0, h)), width, floors, trim, if (inside) .open else .closed, door_x);
    if (shown[1]) try facade(m, f.turned(geo.rotY(std.math.pi)).at(.init(-middle, 0, h)), width, floors, trim, .none, 0);
    if (shown[2] and !stairs) try facade(m, f.turned(geo.rotY(std.math.pi / 2.0)).at(.init(0, 0, h)), h, floors, trim, .none, 0);
    if (shown[3]) try facade(m, f.turned(geo.rotY(-std.math.pi / 2.0)).at(.init(0, 0, h)), h, floors, trim, .none, 0);

    // The roof: some with tiles, most flat with a low wall around.
    if (!stairs and floors > 1 and m.chance(0.45)) {
        const slope: f32 = 0.42;
        for ([_]f32{ -1, 1 }) |s| {
            const side = f.at(.init(0, top + 0.95, s * h / 2)).turned(geo.rotX(s * slope));
            try m.box(.roof, side, .zero, .init(h + 0.1, 0.08, h / 2 / @cos(@as(f32, slope)) + 0.15), hex(0xc7643a));
        }
        for ([_]f32{ -1, 1 }) |s| {
            const e = f.turned(geo.rotY(if (s > 0) 0 else std.math.pi));
            const outline = [_][2]f32{ .{ -h, 0 }, .{ h, 0 }, .{ 0, 1.95 } };
            const gable = try shapes.extrude(m.gpa, &.{&outline}, .{ .depth = 0.2 });
            try m.add(.plaster, e.turned(geo.rotY(std.math.pi / 2.0)).at(.init(0, top, h - 0.12)), gable, .zero, .one, color);
        }
    } else {
        try m.box(.paver, f, .init(middle, top, 0), .init(width - 0.05, 0.03, h - 0.05), hex(0xb0705a));
        const rail: f32 = 0.28;
        for ([_]f32{ -1, 1 }) |s| {
            try m.solid(.plaster, f, .init(middle, top + rail, s * (h - 0.12)), .init(width, rail, 0.12), color);
            // The stairs arrive at the back on the right.
            const open = stairs and s > 0;
            const z0: f32 = if (open) -h + 2.2 else -h;
            try m.solid(.plaster, f, .init(middle + s * (width - 0.12), top + rail, (z0 + h) / 2), .init(0.12, rail, (h - z0) / 2), color);
        }
        if (m.chance(0.5)) {
            // A water tank, as on every roof.
            const p: Vec3 = .init(middle - width * 0.5, top, -h * 0.5);
            try m.pole(.plain, f, p, 1.3, 0.55, hex(0x2b2b2d));
            try m.add(.plain, f, try shapes.cone(m.gpa, .{ .radius = 0.56, .height = 0.3, .segments = 12 }), p.add(.init(0, 1.45, 0)), .one, hex(0x2b2b2d));
            try m.collider(f, p.add(.init(0, 0.7, 0)), .init(0.5, 0.7, 0.5));
        } else {
            // A line of washing.
            const z = -h * 0.3;
            for ([_]f32{ -0.6, 0.6 }) |s| try m.pole(.wood, f, .init(middle + s * width, top, z), 1.8, 0.04, hex(0x7a5a3a));
            try m.box(.plain, f, .init(middle, top + 1.75, z), .init(width * 0.6, 0.008, 0.008), hex(0xdddddd));
            for (0..4) |i| {
                const x = middle + (-0.42 + 0.28 * @as(f32, @floatFromInt(i))) * width;
                try m.box(.plain, f, .init(x, top + 1.38, z), .init(0.32, 0.36, 0.012), m.pick(m.theme.walls));
            }
        }
    }

    if (stairs) {
        const lane = (right + h) / 2;
        const lane_half = (h - right) / 2;
        const count = 16;
        const run: f32 = 6.8;
        const front = h - 0.2;
        for (0..count) |i| {
            const n: f32 = @floatFromInt(i);
            const y = storey * (n + 1) / count;
            const deep = run / count;
            try m.box(.stone, f, .init(lane, y / 2, front - deep * (n + 0.5)), .init(lane_half, y / 2, deep / 2), hex(0xcbb594));
        }
        // Feet glide up a slope rather than bump over each step.
        const angle = std.math.atan2(@as(f32, storey), run);
        const long = std.math.hypot(@as(f32, storey), run) / 2;
        const slope = f.at(.init(lane, storey / 2.0, front - run / 2.0)).turned(geo.rotX(angle));
        try m.collider(slope, .init(0, -0.4, 0), .init(lane_half, 0.4, long));
        // The landing.
        const back = front - run;
        try m.solid(.stone, f, .init(lane, storey / 2.0, (back - h) / 2), .init(lane_half, storey / 2.0, (back + h) / 2), hex(0xcbb594));
        try m.solid(.plaster, f, .init(h - 0.1, storey / 2.0 + 0.45, 0), .init(0.1, storey / 2.0 + 0.45, h), color);
        try m.solid(.plaster, f, .init(lane, storey + 0.4, -h + 0.1), .init(lane_half, 0.45, 0.1), color);
        for ([_]Vec3{ .init(-1, 0, -1), .init(1, 0, -1), .init(1, 0, 1), .init(-1, 0, 1) }) |d| {
            try m.coin(f, .init(middle + d.x * 1.5, top + 0.9, 1.2 + d.z * 1.3));
        }
    }
}

/// The ground floor of a house that can be entered, with a door in the middle of its front.
fn interior(m: *Make, f: Frame, color: Vec3, mayor: bool) !void {
    const h: f32 = cell / 2.0;
    const t: f32 = 0.15;
    const top = storey - 0.3;
    const door: f32 = 0.8;
    const door_top: f32 = 2.55;
    try m.box(.talavera, f, .init(0, 0.01, 0), .init(h, 0.02, h), .one);
    try m.solid(.plaster, f, .init(0, storey / 2.0, -h + t), .init(h, storey / 2.0, t), color);
    for ([_]f32{ -1, 1 }) |s| {
        try m.solid(.plaster, f, .init(s * (h - t), storey / 2.0, 0), .init(t, storey / 2.0, h), color);
        const wide = (h - door) / 2;
        try m.solid(.plaster, f, .init(s * (door + wide), storey / 2.0, h - t), .init(wide, storey / 2.0, t), color);
    }
    try m.solid(.plaster, f, .init(0, (door_top + storey) / 2, h - t), .init(door, (storey - door_top) / 2, t), color);
    try m.solid(.plaster, f, .init(0, (top + storey) / 2, 0), .init(h, (storey - top) / 2, h), hex(0xe8dcc4));
    for (0..6) |i| try m.box(.wood, f, .init(-3.6 + 1.44 * @as(f32, @floatFromInt(i)), top - 0.1, 0), .init(0.09, 0.1, h), hex(0x5a3820));
    try m.doors.append(m.keep, .{
        .hinge = f.at(.init(-door, 0.08, h - t)),
        .width = 2 * door,
        .height = door_top - 0.1,
        .color = if (mayor) hex(0xc9a227) else m.pick(&.{ hex(0x1f7a8c), hex(0x8c2f39), hex(0x2f6b3c), hex(0x7a4a22) }),
        .center = f.point(.init(0, 1, h)),
    });

    // A lamp from the ceiling.
    try m.pole(.plain, f, .init(0, top - 0.8, 0), 0.8, 0.012, hex(0x222222));
    try m.add(.plain, f, try shapes.cone(m.gpa, .{ .radius = 0.32, .height = 0.24, .segments = 14, .caps = false }), .init(0, top - 0.72, 0), .one, hex(0xb5532e));
    try m.ball(.glow, f, .init(0, top - 0.86, 0), .splat(0.1), hex(0xffd890));
    try m.light(f.point(.init(0, top - 1.0, 0)), .init(8, 5.4, 3), 8.5);

    if (mayor) {
        try table(m, f.at(.init(1.7, 0, -1.6)));
        try rug(m, f.at(.init(0, 0, 0.4)));
        try m.box(.wood, f, .init(-2.4, 1.1, -h + 0.4), .init(1.1, 0.7, 0.06), hex(0xc9a227));
        try m.box(.plain, f, .init(-2.4, 1.1, -h + 0.46), .init(0.85, 0.5, 0.03), hex(0x3a3550));
        try m.coin(f, .init(-2.6, 0.9, 2.4));
        try m.coin(f, .init(2.8, 0.9, 2.2));
        try m.light(f.point(.init(1.7, 2.2, -1.6)), .init(4, 3.2, 1.2), 4);
    } else switch (m.random.uintLessThan(u32, 3)) {
        0 => {
            try altar(m, f.at(.init(0, 0, -h + 0.9)));
            try bed(m, f.at(.init(-3, 0, -1.6)));
            try table(m, f.at(.init(2.6, 0, -1.2)));
            try rug(m, f.at(.init(0, 0, 0.8)));
            try m.coin(f, .init(-3, 1.3, -1.2));
            try m.coin(f, .init(2.6, 1.5, -1.2));
            try m.coin(f, .init(3.2, 0.9, 3));
        },
        1 => {
            // A cantina.
            try m.solid(.wood, f, .init(-0.6, 0.55, -2.3), .init(2.6, 0.5, 0.35), hex(0x8a5a30));
            try m.box(.wood, f, .init(-0.6, 1.08, -2.3), .init(2.75, 0.04, 0.45), hex(0x5a3820));
            for (0..2) |level| {
                const y = 1.4 + 0.75 * @as(f32, @floatFromInt(level));
                try m.box(.wood, f, .init(-0.6, y, -h + 0.5), .init(2.6, 0.03, 0.2), hex(0x5a3820));
                for (0..10) |i| {
                    const p: Vec3 = .init(-2.9 + 0.5 * @as(f32, @floatFromInt(i)), y + 0.03, -h + 0.5);
                    const glass = m.pick(&.{ hex(0x3f7d3a), hex(0xc98a2b), hex(0x9c3b2e), hex(0x4f9fb5) });
                    try m.pole(.plain, f, p, 0.3, 0.07, glass);
                    try m.pole(.plain, f, p.add(.init(0, 0.3, 0)), 0.14, 0.028, glass);
                }
            }
            try table(m, f.at(.init(2.7, 0, 1)));
            try table(m, f.at(.init(-2.7, 0, 1.4)));
            for ([_]f32{ -2.2, -0.6, 1 }) |x| try m.coin(f, .init(x, 1.6, -2.3));
            try m.treats.append(m.keep, f.point(.init(2.7, 1.25, 1)));
        },
        else => {
            // A potter's home.
            try altar(m, f.at(.init(1.8, 0, -h + 0.9)));
            try rug(m, f.at(.init(1, 0, 0.4)));
            for (0..3) |i| {
                const y = 0.7 + 0.7 * @as(f32, @floatFromInt(i));
                try m.box(.wood, f, .init(-h + 0.55, y, 0), .init(0.25, 0.03, 2.6), hex(0x7a4a22));
                for (0..6) |k| {
                    const s = 0.16 + 0.08 * m.random.float(f32);
                    const p: Vec3 = .init(-h + 0.55, y + 0.03 + s * 0.9, -2.2 + 0.88 * @as(f32, @floatFromInt(k)));
                    try m.ball(.plain, f, p, .init(s, s * 0.9, s), m.pick(m.theme.walls));
                    try m.pole(.plain, f, p.add(.init(0, s * 0.7, 0)), 0.1, s * 0.45, hex(0x2a211c));
                }
            }
            try m.collider(f, .init(-h + 0.55, 1.2, 0), .init(0.25, 1.2, 2.6));
            for ([_]Vec3{ .init(-2.6, 0.9, -3), .init(3.2, 0.9, 1), .init(3.2, 0.9, 3) }) |p| try m.coin(f, p);
        },
    }
}

/// An ofrenda: steps with candles, marigolds, a portrait and bread.
fn altar(m: *Make, f: Frame) !void {
    const cloths = [_]Vec3{ hex(0xc2247a), hex(0x6a2c91), hex(0xf08a1d) };
    for (cloths, 0..) |cloth, i| {
        const n: f32 = @floatFromInt(i);
        const y = 0.45 * (n + 1);
        const z = 0.35 - 0.35 * n;
        try m.box(.plain, f, .init(0, y / 2, z - 0.25), .init(1.3, y / 2, 0.42), cloth);
        try m.box(.plain, f, .init(0, y, z - 0.25), .init(1.32, 0.02, 0.44), hex(0xfff4e0));
        for (0..5) |k| {
            const x = -1.1 + 0.55 * @as(f32, @floatFromInt(k));
            if (k % 2 == i % 2) {
                try m.pole(.plain, f, .init(x, y, z), 0.24, 0.045, hex(0xf5ead0));
                try m.ball(.glow, f, .init(x, y + 0.31, z), .init(0.03, 0.065, 0.03), hex(0xffb84a));
            } else for ([_]f32{ -0.1, 0, 0.1 }) |d| try m.ball(.plain, f, .init(x + d, y + 0.07, z), .splat(0.08), orange);
        }
    }
    try m.collider(f, .init(0, 0.45, 0), .init(1.3, 0.45, 0.6));
    try m.box(.wood, f, .init(0, 1.85, -0.6), .init(0.34, 0.42, 0.03), hex(0xc79a3a));
    try m.box(.plain, f, .init(0, 1.85, -0.58), .init(0.27, 0.35, 0.03), hex(0x3a3550));
    try m.ball(.plain, f, .init(0, 1.88, -0.55), .init(0.13, 0.17, 0.03), hex(0xf3ead6));
    for (0..13) |i| {
        const a = std.math.pi * @as(f32, @floatFromInt(i)) / 12;
        try m.ball(.plain, f, .init(1.35 * @cos(a), 1.35 + 1.2 * @sin(a), -0.55), .splat(0.13), if (i % 2 == 0) orange else hex(0xffb300));
    }
    try m.light(f.point(.init(0, 1.5, 0.9)), .init(2.6, 1.2, 0.4), 4.5);
    try m.treats.append(m.keep, f.point(.init(0, 0.9, 1.1)));
}

fn bed(m: *Make, f: Frame) !void {
    try m.solid(.wood, f, .init(0, 0.25, 0), .init(0.85, 0.2, 1.4), hex(0x7a4a22));
    try m.box(.wood, f, .init(0, 0.7, -1.38), .init(0.85, 0.6, 0.05), hex(0x7a4a22));
    try m.box(.plain, f, .init(0, 0.52, 0), .init(0.8, 0.1, 1.32), hex(0xf5efe0));
    try m.ball(.plain, f, .init(0, 0.68, -1.0), .init(0.5, 0.12, 0.22), .one);
    const stripes = [_]Vec3{ hex(0xc2247a), hex(0xf08a1d), hex(0x1f7a8c), hex(0xf0cf65), hex(0x6a2c91), hex(0xd9583b), hex(0x2f6b3c) };
    for (stripes, 0..) |s, i| try m.box(.plain, f, .init(0, 0.56, -0.45 + 0.26 * @as(f32, @floatFromInt(i))), .init(0.84, 0.1, 0.13), s);
}

fn table(m: *Make, f: Frame) !void {
    const oak = hex(0x9a6a3a);
    try m.box(.wood, f, .init(0, 0.8, 0), .init(0.75, 0.05, 0.75), oak);
    for ([_]f32{ -0.6, 0.6 }) |x| for ([_]f32{ -0.6, 0.6 }) |z| try m.box(.wood, f, .init(x, 0.4, z), .init(0.05, 0.4, 0.05), oak);
    try m.collider(f, .init(0, 0.42, 0), .init(0.75, 0.43, 0.75));
    try m.ball(.plain, f, .init(0.35, 0.93, -0.3), .init(0.16, 0.12, 0.16), hex(0x1f7a8c));
    for ([_]f32{ -1, 1 }) |s| {
        const seat: Vec3 = .init(s * 1.15, 0, 0);
        const paint = if (s > 0) hex(0xd9583b) else hex(0x1f7a8c);
        try m.solid(.wood, f, seat.add(.init(0, 0.25, 0)), .init(0.24, 0.25, 0.24), paint);
        try m.box(.wood, f, seat.add(.init(s * 0.22, 0.8, 0)), .init(0.03, 0.4, 0.24), paint);
    }
}

fn rug(m: *Make, f: Frame) !void {
    const stripes = [_]Vec3{ hex(0x7a1f2b), hex(0xf08a1d), hex(0x1f7a8c), hex(0xf5ead0), hex(0x7a1f2b), hex(0xf5ead0), hex(0x1f7a8c), hex(0xf08a1d), hex(0x7a1f2b) };
    for (stripes, 0..) |s, i| try m.box(.plain, f, .init(-1.2 + 0.3 * @as(f32, @floatFromInt(i)), 0.035, 0), .init(0.15, 0.015, 0.95), s);
}

fn stall(m: *Make, f: Frame) !void {
    const cloth = m.pick(&.{ hex(0xc2247a), hex(0x1f7a8c), hex(0xd9583b), hex(0x2f6b3c) });
    for ([_]f32{ -1.7, 1.7 }) |x| for ([_]f32{ -1.1, 1.1 }) |z| {
        try m.pole(.wood, f, .init(x, 0, z), 2.3, 0.05, hex(0x7a5a3a));
        try m.collider(f, .init(x, 1.15, z), .init(0.06, 1.15, 0.06));
    };
    for (0..9) |i| {
        const x = -1.76 + 0.44 * @as(f32, @floatFromInt(i));
        const c = if (i % 2 == 0) cloth else hex(0xfaf0dc);
        try m.box(.plain, f, .init(x, 2.33, 0), .init(0.22, 0.035, 1.35), c);
        for ([_]f32{ -1, 1 }) |s| try m.box(.plain, f, .init(x, 2.2, s * 1.35), .init(0.22, 0.14, 0.02), c);
    }
    try m.collider(f, .init(0, 2.3, 0), .init(1.98, 0.07, 1.35));
    try m.solid(.wood, f, .init(0, 0.45, 0), .init(1.4, 0.45, 0.6), hex(0x9a6a3a));
    for (0..5) |i| {
        const x = -1.1 + 0.55 * @as(f32, @floatFromInt(i));
        const fruit = ([_]Vec3{ hex(0xf5a623), hex(0x7cb342), hex(0xd32f2f), hex(0xffd54f), hex(0x8e24aa) })[i];
        for ([_]f32{ -0.3, 0, 0.3 }) |z| for ([_]f32{ -0.12, 0.12 }) |d| try m.ball(.plain, f, .init(x + d, 0.99, z), .splat(0.12), fruit);
    }
    // Crates to climb on.
    const crates = f.at(.init(2.75, 0, 0.5)).turned(geo.rotY(0.3));
    try m.solid(.wood, crates, .init(0, 0.45, 0), .init(0.45, 0.45, 0.45), hex(0xb08a55));
    for ([_]f32{ -1.1, 0, 1.1 }) |x| try m.coin(f, .init(x, 3.2, 0));
}

fn tree(m: *Make, f: Frame) !void {
    try m.solid(.stone, f, .init(0, 0.25, 0), .init(1.2, 0.25, 1.2), hex(0xd9c7a8));
    try m.box(.plain, f, .init(0, 0.5, 0), .init(1.0, 0.02, 1.0), hex(0x4a3524));
    try m.add(.wood, f, try shapes.cylinder(m.gpa, .{ .top_radius = 0.14, .bottom_radius = 0.24, .height = 3, .segments = 9 }), .init(0, 2, 0), .one, hex(0x6b4a30));
    try m.collider(f, .init(0, 1.8, 0), .init(0.2, 1.8, 0.2));
    for (0..9) |i| {
        const a = std.math.tau * @as(f32, @floatFromInt(i)) / 8;
        const r: f32 = if (i == 8) 0 else 1.15;
        const p: Vec3 = .init(r * @cos(a), 4 + (if (i == 8) @as(f32, 0.9) else 0.5 * m.random.float(f32)), r * @sin(a));
        const s = 0.95 + 0.35 * m.random.float(f32);
        try m.ball(.plain, f, p, .init(s, s * 0.8, s), m.theme.leaves.scale(0.75 + 0.45 * m.random.float(f32)));
    }
    for ([_]Vec3{ .init(-0.8, 0.5, -0.8), .init(0.8, 0.5, 0.8) }) |p| try flowers(m, f, p, 0.9);
    // Benches.
    try m.solid(.plain, f, .init(0, 0.42, 2.6), .init(0.9, 0.05, 0.25), hex(0x2f5d4a));
    for ([_]f32{ -0.75, 0.75 }) |x| try m.box(.plain, f, .init(x, 0.2, 2.6), .init(0.05, 0.2, 0.2), hex(0x1d2322));
    try m.box(.plain, f, .init(0, 0.8, 2.38), .init(0.9, 0.18, 0.03), hex(0x2f5d4a));
}

/// Eight sides, as two boxes turned against each other and two more.
fn round(m: *Make, f: Frame, y: f32, radius: f32, half_height: f32) !void {
    for (0..4) |i| {
        const g = f.turned(geo.rotY(std.math.pi / 4.0 * @as(f32, @floatFromInt(i))));
        try m.collider(g, .init(0, y, 0), .init(radius * 0.92, half_height, radius * 0.4));
    }
}

fn bandstand(m: *Make, f: Frame) !void {
    const r: f32 = 3;
    const pale = hex(0xe8dcc4);
    try m.add(.stone, f, try shapes.cylinder(m.gpa, .{ .top_radius = r, .bottom_radius = r, .height = 0.9, .segments = 8 }), .init(0, 0.45, 0), .one, pale);
    try round(m, f, 0.45, r, 0.45);
    for ([_]f32{ -1, 1 }) |s| for (0..3) |i| {
        const n: f32 = @floatFromInt(i);
        try m.solid(.stone, f, .init(0, 0.15 * (n + 0.5), s * (r + 0.6 - 0.35 * n)), .init(1, 0.15 * (n + 0.5), 0.35), pale);
    };
    for (0..8) |i| {
        const a = std.math.tau * (@as(f32, @floatFromInt(i)) + 0.5) / 8;
        const p: Vec3 = .init(2.65 * @sin(a), 0.9, 2.65 * @cos(a));
        try m.pole(.plain, f, p, 2.7, 0.06, hex(0x1f5a50));
        try m.collider(f, p.add(.init(0, 1.3, 0)), .init(0.07, 1.3, 0.07));
        if (i % 4 != 3) {
            // A rail on each side without steps.
            const b = f.turned(geo.rotY(std.math.tau * (@as(f32, @floatFromInt(i)) + 1) / 8));
            try m.solid(.plain, b, .init(0, 1.75, 2.45), .init(1.0, 0.03, 0.03), hex(0x1f5a50));
            for (0..7) |k| try m.box(.plain, b, .init(-0.9 + 0.3 * @as(f32, @floatFromInt(k)), 1.32, 2.45), .init(0.015, 0.42, 0.015), hex(0x1f5a50));
        }
    }
    const roof = [_][2]f32{ .{ 0, 5.6 }, .{ 0.25, 5.2 }, .{ 1.3, 4.5 }, .{ 3.2, 3.7 }, .{ 3.2, 3.55 }, .{ 0, 3.55 } };
    try m.add(.plain, f, try shapes.lathe(m.gpa, &roof, .{ .segments = 8, .smooth = 0 }), .zero, .one, m.theme.dome);
    try m.collider(f, .init(0, 3.75, 0), .init(2.6, 0.2, 2.6));
    try m.ball(.plain, f, .init(0, 5.75, 0), .splat(0.2), hex(0xd9a530));
    if (m.theme.lamps > 0) try m.light(f.point(.init(0, 3.2, 0)), Vec3.init(9, 6, 3).scale(m.theme.lamps), 10);
    for (0..5) |i| {
        const a = std.math.tau * @as(f32, @floatFromInt(i)) / 5;
        try m.coin(f, .init(1.3 * @sin(a), 1.8, 1.3 * @cos(a)));
    }
}

fn fountain(m: *Make, f: Frame) !void {
    const pale = hex(0xcdbb9c);
    const basin = [_][2]f32{ .{ 0, 0.35 }, .{ 2, 0.35 }, .{ 2, 0.8 }, .{ 2.35, 0.8 }, .{ 2.45, 0 }, .{ 0, 0 } };
    try m.add(.stone, f, try shapes.lathe(m.gpa, &basin, .{ .segments = 8, .smooth = 0 }), .zero, .one, pale);
    try m.add(.plain, f, try shapes.cylinder(m.gpa, .{ .top_radius = 2.02, .bottom_radius = 2.02, .height = 0.1, .segments = 8 }), .init(0, 0.62, 0), .one, hex(0x3aa0b8));
    const column = [_][2]f32{ .{ 0, 2.3 }, .{ 0.12, 2.25 }, .{ 0.14, 1.75 }, .{ 0.95, 1.8 }, .{ 0.95, 1.7 }, .{ 0.2, 1.4 }, .{ 0.3, 0.3 }, .{ 0, 0.3 } };
    try m.add(.stone, f, try shapes.lathe(m.gpa, &column, .{ .segments = 12 }), .zero, .one, pale);
    try round(m, f, 0.4, 2.4, 0.4);
    try m.collider(f, .init(0, 1.2, 0), .init(0.5, 0.6, 0.5));
}

/// Marigolds around the way to the next city.
fn buildArch(m: *Make, f: Frame) !void {
    const count = 34;
    for (0..count) |i| {
        const t = @as(f32, @floatFromInt(i)) / (count - 1);
        const side: f32 = if (t < 0.5) -1 else 1;
        // Up one leg, over the top, and down the other.
        const s = 1 - @abs(2 * t - 1);
        const p: Vec3 = if (s < 0.45) .init(side * 1.7, s / 0.45 * 2.2 + 0.1, 0) else blk: {
            const a = (s - 0.45) / 0.55 * std.math.pi / 2.0;
            break :blk .init(side * 1.7 * @cos(a), 2.3 + 1.7 * @sin(a), 0);
        };
        for (0..5) |k| {
            const a = std.math.tau * @as(f32, @floatFromInt(k)) / 5 + t * 7;
            const d: Vec3 = .init(0.17 * @cos(a), 0.12 * (m.random.float(f32) - 0.5), 0.17 * @sin(a));
            try m.ball(.plain, f, p.add(d), .splat(0.15 + 0.05 * m.random.float(f32)), if ((i + k) % 3 == 0) hex(0xffb300) else orange);
        }
    }
    for ([_]f32{ -1, 1 }) |s| {
        try m.collider(f, .init(s * 1.7, 1.2, 0), .init(0.25, 1.2, 0.25));
        try flowers(m, f, .init(s * 2.4, 0, 0.3), 1.3);
    }
}

fn church(m: *Make, f: Frame) !void {
    const color = m.theme.church;
    const dome = m.theme.dome;
    const pale = hex(0xf2e6cc);
    const w: f32 = 6;
    const front: f32 = 8;
    const back: f32 = -9;
    const top: f32 = 9;
    const t: f32 = 0.3;
    const long = (front - back) / 2.0;
    const mid = (front + back) / 2.0;

    try m.box(.talavera, f, .init(0, 0.02, mid), .init(w, 0.02, long), .one);
    for ([_]f32{ -1, 1 }) |s| {
        try m.solid(.plaster, f, .init(s * (w - t), top / 2.0, mid), .init(t, top / 2.0, long), color);
        try m.solid(.plaster, f, .init(s * 3.8, top / 2.0, front - t), .init(2.2, top / 2.0, t), color);
    }
    try m.solid(.plaster, f, .init(0, top / 2.0, back + t), .init(w, top / 2.0, t), color);
    try m.solid(.plaster, f, .init(0, 6.8, front - t), .init(1.6, 2.2, t), color);
    try m.solid(.plaster, f, .init(0, top + 0.2, mid), .init(w, 0.2, long), pale);
    // A curved gable, columns beside the door and a round window.
    const gable = [_][2]f32{ .{ -4, 0 }, .{ 4, 0 }, .{ 3.6, 0.9 }, .{ 2.2, 1.2 }, .{ 1.6, 2.2 }, .{ 0, 2.8 }, .{ -1.6, 2.2 }, .{ -2.2, 1.2 }, .{ -3.6, 0.9 } };
    try m.add(.plain, f, try shapes.extrude(m.gpa, &.{&gable}, .{ .depth = 0.6 }), .init(0, top + 0.2, front - t), .one, color);
    for ([_]f32{ -3.1, -2.1, 2.1, 3.1 }) |x| {
        try m.pole(.stone, f, .init(x, 0, front + 0.15), 5, 0.24, pale);
        try m.box(.stone, f, .init(x, 5.1, front + 0.15), .init(0.33, 0.12, 0.33), pale);
        try m.box(.stone, f, .init(x, 0.25, front + 0.15), .init(0.33, 0.25, 0.33), pale);
    }
    try m.box(.stone, f, .init(0, 5.4, front + 0.1), .init(3.7, 0.18, 0.4), pale);
    try m.box(.plaster, f, .init(0, top + 0.1, front), .init(4.2, 0.15, 0.25), pale);
    const facing = f.turned(geo.rotX(std.math.pi / 2.0));
    try m.add(.plain, facing, try shapes.torus(m.gpa, .{ .radius = 0.95, .tube_radius = 0.16, .segments = 20, .tube_segments = 6 }), .init(0, front + 0.02, -7.2), .one, pale);
    try m.add(.glow, facing, try shapes.cylinder(m.gpa, .{ .top_radius = 0.9, .bottom_radius = 0.9, .height = 0.1, .segments = 20 }), .init(0, front, -7.2), .one, if (m.theme.lit > 0.3) hex(0xffb347) else hex(0x5a86a8));
    try cross(m, f.at(.init(0, top + 3, front - t)), 1);

    for ([_]f32{ -1, 1 }) |s| {
        const tower = f.at(.init(s * 6.9, 0, front - 1.4));
        try m.solid(.plaster, tower, .init(0, 6, 0), .init(1.8, 6, 1.8), color);
        for ([_]f32{ 4, 8, 12 }) |y| try m.box(.stone, tower, .init(0, y, 0), .init(1.95, 0.15, 1.95), pale);
        // An open belfry with a bell.
        for ([_]f32{ -1.3, 1.3 }) |x| for ([_]f32{ -1.3, 1.3 }) |z| try m.box(.plaster, tower, .init(x, 13.6, z), .init(0.35, 1.5, 0.35), color);
        try m.box(.stone, tower, .init(0, 15.2, 0), .init(1.95, 0.18, 1.95), pale);
        const bell = [_][2]f32{ .{ 0, 1.1 }, .{ 0.3, 1.0 }, .{ 0.42, 0.4 }, .{ 0.65, 0 }, .{ 0, 0 } };
        try m.add(.plain, tower, try shapes.lathe(m.gpa, &bell, .{ .segments = 14 }), .init(0, 13.2, 0), .one, hex(0x9a6a2a));
        const cap = [_][2]f32{ .{ 0, 2.4 }, .{ 0.2, 2.1 }, .{ 0.9, 1.7 }, .{ 1.45, 0.9 }, .{ 1.6, 0 }, .{ 0, 0 } };
        try m.add(.plain, tower, try shapes.lathe(m.gpa, &cap, .{ .segments = 16 }), .init(0, 15.3, 0), .one, dome);
        try cross(m, tower.at(.init(0, 17.6, 0)), 0.6);
        const face = tower.at(.init(0, 0, 1.8));
        try window(m, face.at(.init(0, 6, 0)), pale, false);
        try window(m, face.at(.init(0, 9.8, 0)), pale, false);
    }
    // The dome at the back.
    try m.add(.plaster, f, try shapes.cylinder(m.gpa, .{ .top_radius = 3.4, .bottom_radius = 3.4, .height = 1.8, .segments = 8 }), .init(0, top + 1.2, -4.5), .one, color);
    const big = [_][2]f32{ .{ 0, 4.4 }, .{ 0.35, 4.3 }, .{ 0.4, 3.6 }, .{ 1.6, 3.2 }, .{ 2.7, 2.2 }, .{ 3.4, 0.6 }, .{ 3.5, 0 }, .{ 0, 0 } };
    try m.add(.plain, f, try shapes.lathe(m.gpa, &big, .{ .segments = 24 }), .init(0, top + 2.1, -4.5), .one, dome);
    try cross(m, f.at(.init(0, top + 6.5, -4.5)), 0.8);

    // Inside: columns, benches and a golden wall behind the altar.
    for ([_]f32{ -1, 1 }) |s| {
        for ([_]f32{ -5, -1, 3 }) |z| {
            try m.pole(.stone, f, .init(s * 4.4, 0, z), top, 0.35, pale);
            try m.collider(f, .init(s * 4.4, top / 2.0, z), .init(0.3, top / 2.0, 0.3));
        }
        for ([_]f32{ -2.2, -0.4, 1.4, 3.2 }) |z| {
            try m.solid(.wood, f, .init(s * 2.5, 0.25, z), .init(1.2, 0.22, 0.25), hex(0x7a4a22));
            try m.box(.wood, f, .init(s * 2.5, 0.75, z + 0.25), .init(1.2, 0.35, 0.04), hex(0x7a4a22));
        }
    }
    const gold = hex(0xd9a530);
    try m.box(.plain, f, .init(0, 3, back + 0.75), .init(3.2, 3, 0.15), hex(0x8a2f2a));
    for ([_]f32{ -2.8, -1.2, 1.2, 2.8 }) |x| try m.pole(.plain, f, .init(x, 0, back + 1.05), 5.4, 0.16, gold);
    for ([_]f32{ 2.8, 5.5 }) |y| try m.box(.plain, f, .init(0, y, back + 1), .init(3.4, 0.14, 0.3), gold);
    try m.ball(.glow, f, .init(0, 4.3, back + 1), .init(0.6, 0.6, 0.08), hex(0xffc75a));
    try altar(m, f.at(.init(0, 0, back + 2.4)));
    try m.light(f.point(.init(0, 6, -3)), .init(22, 15, 8), 14);
    try m.light(f.point(.init(0, 6, 4)), .init(16, 11, 6), 11);
    for (0..5) |i| try m.coin(f, .init(0, 0.9, 5 - 2 * @as(f32, @floatFromInt(i))));
}

fn cross(m: *Make, f: Frame, size: f32) !void {
    const gold = hex(0xd9a530);
    try m.box(.plain, f, .init(0, 0.5 * size, 0), .init(0.07 * size, 0.6 * size, 0.07 * size), gold);
    try m.box(.plain, f, .init(0, 0.7 * size, 0), .init(0.32 * size, 0.07 * size, 0.07 * size), gold);
}

/// What stands around the city, out of reach.
fn horizon(m: *Make, half: [2]f32) !void {
    const f: Frame = .{};
    const reach = std.math.hypot(half[0], half[1]);
    const earth = switch (m.theme.horizon) {
        .hills => hex(0x8f8450),
        .mountains => hex(0x1b2030),
        .metropolis => hex(0x6a5a58),
    };
    try m.box(.plain, f, .init(0, -1.6, 0), .init(420, 1, 420), earth);
    switch (m.theme.horizon) {
        .hills => for (0..11) |i| {
            const a = std.math.tau * @as(f32, @floatFromInt(i)) / 11 + 0.3 * m.random.float(f32);
            const wide = 62 + 25 * m.random.float(f32);
            const tall = 26 + 26 * m.random.float(f32);
            const away = reach + wide + 1;
            const middle: Vec3 = .init(away * @cos(a), -2, away * @sin(a));
            try m.add(.plain, f, try shapes.sphere(m.gpa, .{ .radius = 1, .segments = 28, .rings = 16 }), middle, .init(wide, tall, wide), earth.scale(0.8 + 0.4 * m.random.float(f32)));
            // Houses all the way up.
            for (0..70) |_| {
                const b = a + std.math.pi + 2.6 * (m.random.float(f32) - 0.5);
                const r = 0.35 + 0.55 * m.random.float(f32);
                const y = tall * @sqrt(1 - r * r);
                const p = middle.add(.init(wide * r * @cos(b), y, wide * r * @sin(b)));
                if (@abs(p.x) < half[0] + 5 and @abs(p.z) < half[1] + 5) continue;
                const g: Frame = .{ .p = p, .q = geo.rotY(-b) };
                const size: Vec3 = .init(2.2 + m.random.float(f32), 1.8 + 1.6 * m.random.float(f32), 2.2 + 1.4 * m.random.float(f32));
                const paint = m.pick(m.theme.walls);
                try m.box(.plaster, g, .zero, size, paint);
                for ([_]f32{ -1, 0.7 }) |z| try m.box(.plain, g, .init(size.x, size.y * 0.35, z), .init(0.05, 0.6, 0.45), hex(0x2d3a40));
            }
        },
        .mountains => for (0..2) |ring| for (0..12) |i| {
            const n: f32 = @floatFromInt(ring);
            const a = std.math.tau * (@as(f32, @floatFromInt(i)) + 0.5 * n) / 12 + 0.25 * m.random.float(f32);
            const wide = 55 + 30 * n + 20 * m.random.float(f32);
            const tall = 24 + 30 * n + 18 * m.random.float(f32);
            const away = reach + wide + 1 + 60 * n;
            try m.add(.plain, f, try shapes.sphere(m.gpa, .{ .radius = 1, .segments = 9, .rings = 8 }), .init(away * @cos(a), -4, away * @sin(a)), .init(wide, tall, wide), earth.scale(1 + 0.8 * n));
            if (ring == 0) for (0..10) |_| {
                // Lights of villages.
                const b = a + std.math.pi + 1.6 * (m.random.float(f32) - 0.5);
                const r = 0.7 + 0.25 * m.random.float(f32);
                const p: Vec3 = .init(away * @cos(a) + wide * r * @cos(b), tall * @sqrt(1 - r * r) - 2, away * @sin(a) + wide * r * @sin(b));
                try m.ball(.glow, f, p, .splat(0.3), hex(0xffb84a));
            };
        },
        .metropolis => {
            for (0..150) |_| {
                const a = std.math.tau * m.random.float(f32);
                const away = reach + 12 + 120 * m.random.float(f32);
                const wide = 4 + 5 * m.random.float(f32);
                const tall = 5 + 30 * std.math.pow(f32, m.random.float(f32), 3) + away * 0.03;
                const g: Frame = .{ .p = .init(away * @cos(a), -1, away * @sin(a)), .q = geo.rotY(@floatFromInt(m.random.uintLessThan(u32, 4))) };
                try m.box(.plaster, g, .init(0, tall / 2, 0), .init(wide, tall / 2, wide), m.pick(m.theme.walls).scale(0.75));
                var y: f32 = 2;
                while (y < tall - 1) : (y += 3) for ([_]f32{ -0.6, 0, 0.6 }) |x| if (m.chance(0.4)) {
                    for ([_]f32{ 0, 1, 2, 3 }) |k| try m.box(.glow, g.turned(geo.rotY(k * std.math.pi / 2.0)), .init(x * wide, y, wide), .init(0.8, 0.6, 0.05), hex(0xffc978));
                };
            }
            // The tower of the old centre, and the volcanoes.
            const g: Frame = .{ .p = .init(-reach - 25, -1, -40), .q = geo.rotY(0.4) };
            for (0..4) |i| {
                const n: f32 = @floatFromInt(i);
                try m.box(.stone, g, .init(0, 14 + 15 * n, 0), .init(9 - 2 * n, 14 - 2 * n, 9 - 2 * n), hex(0x8fa3b5));
            }
            try m.pole(.plain, g, .init(0, 65, 0), 22, 0.5, hex(0xc0c0c8));
            for ([_][4]f32{ .{ -70, -310, 120, 95 }, .{ 120, -330, 150, 78 } }) |v| {
                const cone = [_][2]f32{ .{ 0, 0.95 }, .{ 0.07, 0.95 }, .{ 0.3, 0.55 }, .{ 0.6, 0.22 }, .{ 1, 0 } };
                const snow = [_][2]f32{ .{ 0, 0.965 }, .{ 0.075, 0.965 }, .{ 0.2, 0.735 } };
                try m.add(.plain, f, try shapes.lathe(m.gpa, &cone, .{ .segments = 28 }), .init(v[0], -2, v[1]), .init(v[2], v[3], v[2]), hex(0x5a4a68));
                try m.add(.plain, f, try shapes.lathe(m.gpa, &snow, .{ .segments = 28 }), .init(v[0], -2, v[1]), .init(v[2], v[3], v[2]), hex(0xf6ecec));
            }
        },
    }
}

fn paintSky(gpa: Allocator, theme: *const cities.Theme) !zenity.Environment {
    const w = 512;
    const h = 256;
    const colors = try gpa.alloc(Vec3, w * h);
    defer gpa.free(colors);
    const to_sun = theme.to_sun.normalize();
    var prng: std.Random.DefaultPrng = .init(9);
    const random = prng.random();
    for (colors, 0..) |*c, i| {
        const d = zenity.Environment.uvToDirection(.{ (@as(f32, @floatFromInt(i % w)) + 0.5) / w, (@as(f32, @floatFromInt(i / w)) + 0.5) / h });
        const up = std.math.clamp(d.y, 0, 1);
        c.* = theme.haze.lerp(theme.middle, @min(1, @sqrt(up * 5))).lerp(theme.zenith, std.math.pow(f32, up, 0.8));
        const near = @max(0, d.dot(to_sun));
        c.* = c.add(theme.sun.scale(0.12 * std.math.pow(f32, near, 12) + 0.25 * std.math.pow(f32, near, 90)));
        if (d.y > 0.02) {
            const flat = d.scale(1 / (d.y + 0.12));
            const n = zenity.noise.layered(.init(flat.x * 0.9, 3.3, flat.z * 0.9), .{ .seed = 4 });
            const cover = std.math.clamp((n - 0.02) * 2.6, 0, 1) * @min(1, d.y * 5) * theme.clouds;
            const bright = theme.haze.lerp(theme.sun.scale(0.45), 0.5).add(theme.zenith.scale(0.3));
            c.* = c.lerp(bright, cover * 0.75);
            if (random.float(f32) < 0.006 * theme.stars) c.* = c.add(.splat(0.25 + 0.9 * random.float(f32)));
        }
        // The sun, or the moon.
        if (near > 0.9988) c.* = if (theme.stars == 1) .init(1.5, 1.5, 1.35) else theme.sun.scale(3);
    }
    return zenity.Environment.init(gpa, w, h, colors);
}

test "every map can be walked, and has what a level needs" {
    for (cities.all) |theme| {
        const map = theme.map;
        var starts: usize = 0;
        var arches: usize = 0;
        var open: usize = 0;
        var seen: [32][32]bool = @splat(@splat(false));
        var todo: std.ArrayList([2]isize) = .empty;
        defer todo.deinit(std.testing.allocator);
        for (map, 0..) |row, z| {
            try std.testing.expectEqual(map[0].len, row.len);
            for (row, 0..) |c, x| {
                const p = [2]isize{ @intCast(x), @intCast(z) };
                try std.testing.expect(std.mem.indexOfScalar(u8, "#HSCc.oMPTKFA@BNG", c) != null);
                const edge = x == 0 or z == 0 or x == row.len - 1 or z == map.len - 1;
                if (isOpen(c)) {
                    try std.testing.expect(!edge);
                    open += 1;
                }
                if (c == '@') {
                    starts += 1;
                    seen[z][x] = true;
                    try todo.append(std.testing.allocator, p);
                }
                arches += @intFromBool(c == 'A');
                if (c == 'H' or c == 'S') {
                    // It needs a street to be entered from.
                    const front = for (sides) |s| {
                        if (isOpen(at(map, p[0] + s.x, p[1] + s.z))) break true;
                    } else false;
                    try std.testing.expect(front);
                }
                if (c == 'C') {
                    try std.testing.expectEqual('c', at(map, p[0] + 1, p[1] + 1));
                    try std.testing.expect(isOpen(at(map, p[0], p[1] + 2)));
                }
            }
        }
        var reached: usize = 0;
        while (todo.pop()) |p| {
            reached += 1;
            for (sides) |s| {
                const q = [2]isize{ p[0] + s.x, p[1] + s.z };
                if (!isOpen(at(map, q[0], q[1])) or seen[@intCast(q[1])][@intCast(q[0])]) continue;
                seen[@intCast(q[1])][@intCast(q[0])] = true;
                try todo.append(std.testing.allocator, q);
            }
        }
        try std.testing.expectEqual(1, starts);
        try std.testing.expectEqual(1, arches);
        try std.testing.expectEqual(open, reached);
    }
}

test "cities have more coins than they ask for" {
    for (&cities.all, 0..) |*theme, i| {
        var w: World = .init(std.testing.allocator);
        defer w.deinit();
        var c: City = try .init(std.testing.allocator, &w, theme, i + 1);
        defer c.deinit();
        try std.testing.expect(c.coins.len >= theme.goal + 10);
        try std.testing.expect(c.doors.len >= 5);
        for (c.pieces) |q| try q.mesh.validate();
    }
}
