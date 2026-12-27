//! Runs the game in a browser: turns what the player does into `Controls`, and draws with WebGPU.

const std = @import("std");
const zenity = @import("zenity");
const Game = @import("Game.zig");
const City = Game.City;
const hud = @import("hud.zig");
const Input = zenity.Input;
const Renderer = zenity.web.Renderer;

comptime {
    zenity.web.exportApp(App);
    @export(&visit, .{ .name = "calaca_visit" });
    @export(&warp, .{ .name = "calaca_warp" });
    @export(&look, .{ .name = "calaca_look" });
    @export(&skipHud, .{ .name = "calaca_skip_hud" });
    @export(&jump, .{ .name = "calaca_jump" });
    @export(&strike, .{ .name = "calaca_strike" });
    @export(&die, .{ .name = "calaca_die" });
    @export(&playerX, .{ .name = "calaca_x" });
    @export(&playerY, .{ .name = "calaca_y" });
    @export(&playerZ, .{ .name = "calaca_z" });
    @export(&playerYaw, .{ .name = "calaca_yaw" });
    @export(&foeCount, .{ .name = "calaca_foe_count" });
    @export(&foeKind, .{ .name = "calaca_foe_kind" });
    @export(&foeX, .{ .name = "calaca_foe_x" });
    @export(&foeZ, .{ .name = "calaca_foe_z" });
    @export(&cityTime, .{ .name = "calaca_city_time" });
    @export(&playerFacing, .{ .name = "calaca_facing" });
    @export(&freezeCamera, .{ .name = "calaca_camera" });
    @export(&unfreezeCamera, .{ .name = "calaca_unfreeze" });
    @export(&setHideHud, .{ .name = "calaca_hide_hud" });
}

var running: ?*App = null;

/// For testing, from the browser's console: calaca.exports.calaca_visit(1, true) goes to the second city, and
/// opens its arch at once.
fn visit(index: usize, open: bool) callconv(.c) void {
    const app = running orelse return;
    if (index >= Game.cities.all.len) return;
    app.game.wanted = index;
    app.game.phase = .playing;
    app.open_arch = open;
}

fn warp(x: f32, y: f32, z: f32, yaw: f32, pitch: f32) callconv(.c) void {
    const app = running orelse return;
    const g = &app.game;
    g.player.body.deinit(&g.world);
    g.player.body = zenity.physics.Character.init(&g.world, .{
        .feet = .init(x, y, z),
        .radius = 0.3,
        .height = 1.7,
        .layers = 2,
        .touches = 1,
    }) catch return;
    g.player.before = g.player.body.feet();
    g.player.facing = yaw;
    g.player.dead = null;
    g.player.health = Game.max_health;
    g.player.safe = 0;
    g.yaw = yaw;
    g.pitch = pitch;
    g.eye_target = g.player.before.add(.init(0, 1.4, 0));
    g.distance = 6;
}

fn look(yaw: f32, pitch: f32) callconv(.c) void {
    const app = running orelse return;
    app.game.yaw = yaw;
    app.game.pitch = pitch;
}

fn skipHud() callconv(.c) void {
    const app = running orelse return;
    app.game.city_time = 14;
}

fn jump() callconv(.c) void {
    const app = running orelse return;
    app.game.player.jump_wanted = 0.14;
}

fn strike() callconv(.c) void {
    const app = running orelse return;
    app.game.player.strike_wanted = 0.18;
}

fn die() callconv(.c) void {
    const app = running orelse return;
    app.game.player.health = 0;
    app.game.player.dead = 0;
    app.game.player.velocity = .zero;
}

fn playerX() callconv(.c) f32 {
    const app = running orelse return 0;
    return app.game.player.body.feet().x;
}

fn playerY() callconv(.c) f32 {
    const app = running orelse return 0;
    return app.game.player.body.feet().y;
}

fn playerZ() callconv(.c) f32 {
    const app = running orelse return 0;
    return app.game.player.body.feet().z;
}

fn playerYaw() callconv(.c) f32 {
    const app = running orelse return 0;
    return app.game.yaw;
}

fn foeCount() callconv(.c) u32 {
    const app = running orelse return 0;
    return @intCast(app.game.foes.items.len);
}

fn foeKind(i: u32) callconv(.c) u32 {
    const app = running orelse return 0;
    if (i >= app.game.foes.items.len) return 0;
    return @intFromEnum(app.game.foes.items[i].kind);
}

fn foeX(i: u32) callconv(.c) f32 {
    const app = running orelse return 0;
    if (i >= app.game.foes.items.len) return 0;
    return app.game.foes.items[i].position.x;
}

fn foeZ(i: u32) callconv(.c) f32 {
    const app = running orelse return 0;
    if (i >= app.game.foes.items.len) return 0;
    return app.game.foes.items[i].position.z;
}

fn cityTime() callconv(.c) f32 {
    const app = running orelse return 0;
    return app.game.city_time;
}

fn playerFacing() callconv(.c) f32 {
    const app = running orelse return 0;
    return app.game.player.facing;
}

var frozen_camera: ?zenity.Camera = null;
var hide_hud = false;

fn freezeCamera(px: f32, py: f32, pz: f32, tx: f32, ty: f32, tz: f32, fov: f32) callconv(.c) void {
    frozen_camera = .{
        .position = .init(px, py, pz),
        .target = .init(tx, ty, tz),
        .fov_y = fov,
        .far = 700,
    };
}

fn unfreezeCamera() callconv(.c) void {
    frozen_camera = null;
}

fn setHideHud(on: bool) callconv(.c) void {
    hide_hud = on;
}

const App = struct {
    game: Game,
    last_time: f64,
    captured: bool,
    open_arch: bool,

    pub fn init(app: *App, gpa: std.mem.Allocator, renderer: *Renderer) !void {
        app.last_time = 0;
        app.captured = false;
        app.open_arch = false;
        running = app;
        const g = &app.game;
        try g.init(gpa, 0);
        var meshes: std.ArrayList(*const zenity.Mesh) = .empty;
        defer meshes.deinit(gpa);
        try g.meshes(&meshes);
        for (meshes.items) |m| try renderer.addMesh(m);
        for (&g.textures.values) |*t| try renderer.addTexture(t);
        try renderer.addTexture(g.font.font.texture);
        try addCity(g, renderer);
        zenity.web.capturePointer(true);
    }

    fn addCity(g: *Game, renderer: *Renderer) !void {
        for (g.city.pieces) |*p| try renderer.addMesh(&p.mesh);
        try renderer.addEnvironment(&g.city.sky);
    }

    pub fn frame(app: *App, renderer: *Renderer, f: zenity.web.Frame) !void {
        const g = &app.game;
        const seconds: f32 = @floatCast(std.math.clamp(f.time - app.last_time, 0, 0.1));
        app.last_time = f.time;
        try g.update(seconds, app.controls(f, seconds), f.audio);
        if (g.wanted) |index| {
            for (g.city.pieces) |*p| renderer.removeMesh(&p.mesh);
            try renderer.removeEnvironment(&g.city.sky);
            try g.enter(index);
            try addCity(g, renderer);
            if (app.open_arch) {
                g.purse = g.theme().goal;
                g.bull_beaten = true;
                g.church_visited = true;
                g.shovel_found = true;
            }
            app.open_arch = false;
        }
        if (frozen_camera) |camera| g.camera = camera;
        var scene = try g.draw(f.width, f.height, f.scale);
        if (hide_hud) scene.overlay = &.{};
        try renderer.render(scene, f);
    }

    fn controls(app: *App, f: zenity.web.Frame, seconds: f32) Game.Controls {
        const in = f.input;
        const pressed = in.keys_pressed;
        const turn = 2.4 * seconds;
        var c: Game.Controls = .{
            .move = .{
                std.math.clamp(in.axis(.KeyA, .KeyD) + in.axis(.ArrowLeft, .ArrowRight), -1, 1),
                std.math.clamp(in.axis(.KeyS, .KeyW) + in.axis(.ArrowDown, .ArrowUp), -1, 1),
            },
            .look = .{ in.axis(.KeyQ, .KeyE) * turn, 0 },
            .run = in.keys.contains(.ShiftLeft) or in.keys.contains(.ShiftRight) or in.buttons.contains(.right),
            .jump = pressed.contains(.Space),
            .jump_held = in.keys.contains(.Space),
            .attack = pressed.contains(.KeyJ) or pressed.contains(.KeyF) or in.buttons_pressed.contains(.left),
            .confirm = pressed.contains(.Enter) or pressed.contains(.NumpadEnter) or (app.game.phase != .paused and in.buttons_pressed.contains(.left)),
            .pause = pressed.contains(.KeyP),
            .mute = pressed.contains(.KeyM),
            .map = pressed.contains(.Tab),
            .cycle = if (app.game.phase == .title and (pressed.contains(.KeyA) or pressed.contains(.ArrowLeft))) -1 else if (app.game.phase == .title and (pressed.contains(.KeyD) or pressed.contains(.ArrowRight))) 1 else 0,
            .volume_nudge = if (app.game.phase == .paused) in.axis(.ArrowLeft, .ArrowRight) + in.axis(.KeyA, .KeyD) else 0,
            .click = in.buttons_pressed.contains(.left),
            .pointer = in.pointer,
            .screen = .{ @floatFromInt(f.width), @floatFromInt(f.height) },
            .scale = f.scale,
        };
        // Without a captured pointer, dragging turns the camera.
        if (in.pointer_captured or in.buttons.contains(.left) or in.buttons.contains(.right)) {
            c.look[0] += in.movement[0] * 0.0026 / f.scale;
            c.look[1] -= in.movement[1] * 0.0022 / f.scale;
        }
        // Escape lets go of the pointer, and nobody can play without it.
        if (app.captured and !in.pointer_captured and app.game.phase == .playing) c.pause = true;
        app.captured = in.pointer_captured;

        for (in.gamepads) |pad| if (pad.connected) {
            for (&c.move, pad.left) |*to, v| to.* = std.math.clamp(to.* + v, -1, 1);
            c.look[0] += pad.right[0] * 3 * seconds;
            c.look[1] += pad.right[1] * 2 * seconds;
            c.run = c.run or pad.right_trigger > 0.3 or pad.buttons.contains(.left_stick) or pad.buttons.contains(.right_shoulder);
            c.jump = c.jump or pad.pressed.contains(.south);
            c.jump_held = c.jump_held or pad.buttons.contains(.south);
            c.attack = c.attack or pad.pressed.contains(.west) or pad.pressed.contains(.east);
            c.confirm = c.confirm or pad.pressed.contains(.south) or pad.pressed.contains(.start);
            if (app.game.phase == .playing) c.pause = c.pause or pad.pressed.contains(.start);
        };
        app.fingers(f, &c);
        if (!app.game.touch) {
            const want = app.game.phase == .playing or app.game.phase == .leaving or app.game.phase == .title;
            if (want != in.pointer_captured) zenity.web.capturePointer(want);
        }
        return c;
    }

    /// The left half of the screen is a stick, and the right half turns the camera, except for its buttons.
    fn fingers(app: *App, f: zenity.web.Frame, c: *Game.Controls) void {
        const touches = f.input.touches();
        if (touches.len == 0) return;
        if (!app.game.touch) {
            app.game.touch = true;
            zenity.web.capturePointer(false);
        }
        const w: f32 = @floatFromInt(f.width);
        const h: f32 = @floatFromInt(f.height);
        const on = struct {
            fn on(t: Input.Touch, b: [3]f32, x: f32, y: f32, s: f32) bool {
                return std.math.hypot(t.start[0] - (x - b[0] * s), t.start[1] - (y - b[1] * s)) < b[2] * 1.15 * s;
            }
        }.on;
        for (touches) |t| {
            c.click = c.click or t.began;
            c.pointer = t.position;
            if (app.game.phase == .title and t.began) {
                if (t.start[0] < w * 0.28) c.cycle = -1 else if (t.start[0] > w * 0.72) c.cycle = 1 else c.confirm = true;
            } else if (app.game.phase == .playing and t.began and (app.game.show_map or hud.radarAt(w, h, f.scale, t.position))) {
                c.map = true;
            } else if (app.game.phase != .paused) c.confirm = c.confirm or t.began;
            if (on(t, hud.jump_button, w, h, f.scale)) {
                c.jump = c.jump or t.began;
                c.jump_held = c.jump_held or !t.ended;
            } else if (on(t, hud.strike_button, w, h, f.scale)) {
                c.attack = c.attack or t.began;
            } else if (t.start[0] < w / 2) {
                const x = (t.position[0] - t.start[0]) / (56 * f.scale);
                const y = (t.start[1] - t.position[1]) / (56 * f.scale);
                const length = std.math.hypot(x, y);
                if (length < 0.15) continue;
                const shorter = 1 / @max(1, length);
                c.move = .{ x * shorter, y * shorter };
                c.run = length > 1.25;
            } else {
                c.look[0] += t.movement[0] * 0.006 / f.scale;
                c.look[1] -= t.movement[1] * 0.005 / f.scale;
            }
        }
    }
};
