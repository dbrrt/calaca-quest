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
            if (app.open_arch) g.purse = g.theme().goal;
            app.open_arch = false;
        }
        try renderer.render(try g.draw(f.width, f.height, f.scale), f);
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
            .run = in.keys.contains(.ShiftLeft) or in.keys.contains(.ShiftRight),
            .jump = pressed.contains(.Space),
            .jump_held = in.keys.contains(.Space),
            .attack = pressed.contains(.KeyJ) or pressed.contains(.KeyF) or in.buttons_pressed.contains(.left),
            .confirm = pressed.contains(.Enter) or pressed.contains(.NumpadEnter) or in.buttons_pressed.contains(.left),
            .pause = pressed.contains(.KeyP),
            .mute = pressed.contains(.KeyM),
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
            c.confirm = c.confirm or t.began;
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
