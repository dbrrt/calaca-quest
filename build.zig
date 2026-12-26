const std = @import("std");

pub fn build(b: *std.Build) void {
    const optimize = b.standardOptimizeOption(.{});
    const port = b.option(u16, "port", "Port for serve (default: 8080)") orelse 8080;
    const font = b.path("assets/LilitaOne-Regular.ttf");

    // The game itself, for browsers.
    const wasm_target = b.resolveTargetQuery(.{
        .cpu_arch = .wasm32,
        .os_tag = .freestanding,
        .cpu_features_add = std.Target.wasm.featureSet(&.{ .simd128, .bulk_memory }),
    });
    const web_zenity = b.dependency("zenity", .{ .target = wasm_target, .optimize = optimize });
    const game = b.addExecutable(.{
        .name = "calaca",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .strip = optimize != .Debug,
            .target = wasm_target,
            .optimize = optimize,
            .imports = &.{.{ .name = "zenity", .module = web_zenity.module("zenity") }},
        }),
    });
    game.root_module.addAnonymousImport("font", .{ .root_source_file = font });
    game.entry = .disabled;
    game.rdynamic = true;

    const site = b.addWriteFiles();
    _ = site.addCopyFile(game.getEmittedBin(), "calaca.wasm");
    _ = site.addCopyFile(web_zenity.path("src/web/zenity.js"), "zenity.js");
    _ = site.addCopyFile(b.path("web/index.html"), "index.html");
    _ = site.addCopyFile(b.path("web/game.js"), "game.js");
    b.installDirectory(.{ .source_dir = site.getDirectory(), .install_dir = .prefix, .install_subdir = "web" });

    const server = b.addExecutable(.{
        .name = "serve",
        .root_module = b.createModule(.{ .root_source_file = b.path("tools/serve.zig"), .target = b.graph.host }),
    });
    const serve = b.addRunArtifact(server);
    serve.addDirectoryArg(site.getDirectory());
    serve.addArg(b.fmt("{d}", .{port}));
    serve.stdio = .inherit;
    b.step("serve", "Play the game on http://localhost:8080").dependOn(&serve.step);

    // The same game without a browser: tests, and pictures from the CPU renderer.
    const native_zenity = b.dependency("zenity", .{ .target = b.graph.host, .optimize = optimize });
    const core = b.createModule(.{
        .root_source_file = b.path("src/Game.zig"),
        .target = b.graph.host,
        .optimize = optimize,
        .imports = &.{.{ .name = "zenity", .module = native_zenity.module("zenity") }},
    });
    core.addAnonymousImport("font", .{ .root_source_file = font });

    const snapshot = b.addExecutable(.{
        .name = "snapshot",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/snapshot.zig"),
            .target = b.graph.host,
            .optimize = optimize,
            .imports = &.{ .{ .name = "zenity", .module = native_zenity.module("zenity") }, .{ .name = "game", .module = core } },
        }),
    });
    const run_snapshot = b.addRunArtifact(snapshot);
    run_snapshot.setCwd(b.path("."));
    if (b.args) |args| run_snapshot.addArgs(args);
    b.step("shots", "Draw scenes of the game into shots/, without a browser").dependOn(&run_snapshot.step);

    const test_step = b.step("test", "Run the tests");
    // Several at once, because one after the other takes long.
    const tests = b.addTest(.{ .root_module = core, .test_runner = .{ .path = b.path("tools/test_runner.zig"), .mode = .simple } });
    const parts = 5;
    for (0..parts) |part| {
        const run = b.addRunArtifact(tests);
        run.addArgs(&.{ b.fmt("{d}", .{part}), b.fmt("{d}", .{parts}) });
        test_step.dependOn(&run.step);
    }
    test_step.dependOn(&game.step);
    test_step.dependOn(&snapshot.step);
}
