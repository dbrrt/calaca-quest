//! Plays short scenes without a browser and draws them with the CPU renderer: zig build shots -- [name]
//! Names include the stills, and dance, run, jump and strike, which write numbered frames.

const std = @import("std");
const zenity = @import("zenity");
const Game = @import("game");
const Vec3 = zenity.Vec3;

const width = 1280;
const height = 720;

const Shot = struct { name: []const u8, city: usize, play: *const fn (*Game) anyerror!void, camera: ?zenity.Camera = null };

const shots = [_]Shot{
    .{ .name = "title", .city = 0, .play = title },
    .{ .name = "catrina", .city = 0, .play = catrina },
    .{ .name = "paused", .city = 0, .play = paused },
    .{ .name = "map", .city = 0, .play = cityMap },
    .{ .name = "mayor", .city = 0, .play = mayor },
    .{ .name = "guanajuato", .city = 0, .play = run },
    .{ .name = "guanajuato_street", .city = 0, .play = street },
    .{ .name = "guanajuato_above", .city = 0, .play = rest, .camera = .{ .position = .init(-38, 34, 58), .target = .init(4, 0, -6), .far = 700 } },
    .{ .name = "house", .city = 0, .play = house0 },
    .{ .name = "house1", .city = 0, .play = house1 },
    .{ .name = "house2", .city = 1, .play = house2 },
    .{ .name = "fight", .city = 0, .play = fight },
    .{ .name = "bull", .city = 0, .play = bull },
    .{ .name = "church", .city = 0, .play = church },
    .{ .name = "oaxaca", .city = 1, .play = run },
    .{ .name = "oaxaca_street", .city = 1, .play = street },
    .{ .name = "oaxaca_arch", .city = 1, .play = arch },
    .{ .name = "mexico", .city = 2, .play = run },
    .{ .name = "mexico_street", .city = 2, .play = street },
    .{ .name = "mexico_plaza", .city = 2, .play = arch },
    .{ .name = "mexico_above", .city = 2, .play = rest, .camera = .{ .position = .init(20, 30, 70), .target = .init(0, 4, -20), .far = 700 } },
    .{ .name = "puebla", .city = 3, .play = run },
    .{ .name = "taxco", .city = 4, .play = run },
    .{ .name = "won", .city = 4, .play = won },
    .{ .name = "bones", .city = 0, .play = bones },
};

const Clip = struct {
    name: []const u8,
    city: usize,
    setup: *const fn (*Game) anyerror!void,
    step: *const fn (*Game, usize) anyerror!void,
    frames: usize,
    skip: usize,
    close: bool,
};

const clips = [_]Clip{
    .{ .name = "dance", .city = 0, .setup = title, .step = danceStep, .frames = 24, .skip = 3, .close = false },
    .{ .name = "run", .city = 0, .setup = street, .step = runStep, .frames = 16, .skip = 2, .close = true },
    .{ .name = "jump", .city = 0, .setup = ready, .step = jumpStep, .frames = 18, .skip = 2, .close = true },
    .{ .name = "strike", .city = 0, .setup = ready, .step = strikeStep, .frames = 16, .skip = 2, .close = true },
};

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    try std.Io.Dir.cwd().createDirPath(init.io, "shots");
    for (shots) |shot| {
        if (!wanted(args, shot.name)) continue;
        var arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer arena.deinit();
        const g = try arena.allocator().create(Game);
        try g.init(arena.allocator(), shot.city);
        try shot.play(g);
        try save(init, arena.allocator(), g, shot.name, shot.camera, shot.camera != null);
    }
    for (clips) |clip| {
        if (!wanted(args, clip.name)) continue;
        var arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer arena.deinit();
        const g = try arena.allocator().create(Game);
        try g.init(arena.allocator(), clip.city);
        try clip.setup(g);
        var tick: usize = 0;
        for (0..clip.frames) |frame| {
            for (0..clip.skip) |_| {
                try clip.step(g, tick);
                tick += 1;
            }
            const camera = if (clip.close) closeCamera(g) else null;
            const path = try std.fmt.allocPrint(arena.allocator(), "{s}_{d:0>2}", .{ clip.name, frame });
            try save(init, arena.allocator(), g, path, camera, true);
        }
    }
}

fn wanted(args: []const []const u8, name: []const u8) bool {
    if (args.len <= 1) return true;
    for (args[1..]) |a| if (std.mem.eql(u8, a, name)) return true;
    return false;
}

fn save(init: std.process.Init, arena: std.mem.Allocator, g: *Game, name: []const u8, camera: ?zenity.Camera, hide_overlay: bool) !void {
    if (camera) |c| g.camera = c;
    var scene = try g.draw(width, height, 1);
    if (hide_overlay) scene.overlay = &.{};
    var picture: zenity.Framebuffer = try .init(arena, width, height);
    try zenity.renderOn(arena, &picture, scene, std.Thread.getCpuCount() catch 1);
    const path = try std.fmt.allocPrint(arena, "shots/{s}.png", .{name});
    try zenity.png.save(arena, init.io, .cwd(), path, picture);
    var triangles: usize = 0;
    for (scene.instances) |i| triangles += i.mesh.triangles.len;
    std.debug.print("{s}: {d} instances, {d} triangles, {d} lights\n", .{ path, scene.instances.len, triangles, scene.point_lights.len });
}

fn closeCamera(g: *Game) zenity.Camera {
    const feet = g.player.body.feet();
    const yaw = g.player.facing + 0.7;
    const side: Vec3 = .init(-@sin(yaw), 0, -@cos(yaw));
    const target = feet.add(.init(0, 1.15, 0));
    return .{ .position = target.add(side.scale(3.1)).add(.init(0, 0.25, 0)), .target = target, .fov_y = 0.72, .far = 700 };
}

fn go(g: *Game, frames: usize, c: Game.Controls) !void {
    for (0..frames) |_| try g.update(Game.step, c, null);
}

fn put(g: *Game, feet: Vec3, yaw: f32) !void {
    g.player.body.deinit(&g.world);
    g.player.body = try .init(&g.world, .{ .feet = feet, .height = 1.7, .layers = 2, .touches = 1 });
    g.player.before = feet;
    g.player.facing = yaw;
    g.yaw = yaw;
    g.eye_target = feet.add(.init(0, 1.4, 0));
}

fn start(g: *Game) !void {
    try g.update(Game.step, .{ .confirm = true }, null);
}

fn title(g: *Game) !void {
    try go(g, 100, .{});
}

fn catrina(g: *Game) !void {
    try g.update(Game.step, .{ .cycle = 1 }, null);
    try go(g, 100, .{});
}

fn cityMap(g: *Game) !void {
    try start(g);
    try go(g, 20, .{});
    try g.update(Game.step, .{ .map = true }, null);
}

fn mayor(g: *Game) !void {
    try start(g);
    g.foes.clearRetainingCapacity();
    try put(g, g.city.mayor.add(.init(0, 0.2, 0)), 0);
    try go(g, 10, .{});
}

fn paused(g: *Game) !void {
    try start(g);
    try go(g, 20, .{});
    try g.update(Game.step, .{ .pause = true }, null);
    try go(g, 5, .{});
}

fn run(g: *Game) !void {
    try start(g);
    try go(g, 105, .{ .move = .{ 0, 1 }, .run = true });
}

/// After the city name and the hint have gone, so the street is in view.
fn street(g: *Game) !void {
    try start(g);
    try go(g, 800, .{});
    try go(g, 70, .{ .move = .{ 0, 1 }, .run = true });
}

fn ready(g: *Game) !void {
    try start(g);
    g.foes.clearRetainingCapacity();
    try go(g, 20, .{});
}

fn danceStep(g: *Game, _: usize) !void {
    try g.update(Game.step, .{}, null);
}

fn runStep(g: *Game, _: usize) !void {
    try g.update(Game.step, .{ .move = .{ 0, 1 }, .run = true }, null);
}

fn jumpStep(g: *Game, tick: usize) !void {
    try g.update(Game.step, .{ .jump = tick == 0, .jump_held = tick < 10 }, null);
}

fn strikeStep(g: *Game, tick: usize) !void {
    try g.update(Game.step, .{ .attack = tick == 0 }, null);
}

fn rest(g: *Game) !void {
    try start(g);
    try go(g, 5, .{});
}

fn house(g: *Game, index: usize) !void {
    try start(g);
    g.foes.clearRetainingCapacity();
    const d = g.city.doors[index];
    const inwards = d.hinge.q.rotate(.init(0, 0, -1));
    try put(g, d.center.sub(inwards.scale(1.5)).sub(.init(0, 0.8, 0)), std.math.atan2(-inwards.x, -inwards.z));
    try go(g, 80, .{ .move = .{ 0, 1 } });
}
fn house0(g: *Game) !void {
    try house(g, 0);
}
fn house1(g: *Game) !void {
    try house(g, 1);
}
fn house2(g: *Game) !void {
    try house(g, 2);
}

fn fight(g: *Game) !void {
    try start(g);
    const f = &g.foes.items[0];
    try put(g, f.position.add(.init(0.3, 0, 2)), 0);
    try go(g, 1, .{ .attack = true });
    try go(g, 14, .{});
    g.yaw = 0.9;
    try go(g, 1, .{});
}

fn bull(g: *Game) !void {
    try start(g);
    for (g.foes.items) |f| if (f.kind == .bull) {
        try put(g, f.position.add(.init(0, 0, 7)), 0);
        break;
    };
    try go(g, 75, .{});
}

fn church(g: *Game) !void {
    try start(g);
    g.foes.clearRetainingCapacity();
    // Five coins in a row lead to its altar.
    for (g.city.coins, 0..) |c, i| if (i + 4 < g.city.coins.len and g.city.coins[i + 4].x == c.x and @abs(g.city.coins[i + 4].z - c.z + 8) < 0.01) {
        try put(g, .init(c.x, 0.2, c.z + 3), 0);
        return go(g, 20, .{ .move = .{ 0, 1 } });
    };
}

fn arch(g: *Game) !void {
    try start(g);
    g.foes.clearRetainingCapacity();
    g.purse = g.theme().goal;
    g.bull_beaten = true;
    g.church_visited = true;
    g.shovel_found = true;
    try put(g, g.city.arch.add(.init(2, 0.1, 8)), 0.2);
    try go(g, 20, .{});
}

/// Goes through the last arch, to the end of the game.
fn won(g: *Game) !void {
    try start(g);
    g.foes.clearRetainingCapacity();
    g.purse = g.theme().goal;
    g.bull_beaten = true;
    g.church_visited = true;
    g.shovel_found = true;
    try put(g, g.city.arch.add(.init(0, 0.1, 0)), 0);
    try go(g, 260, .{});
}

fn bones(g: *Game) !void {
    try start(g);
    g.player.health = 0;
    g.player.dead = 0;
    try go(g, 26, .{});
}
