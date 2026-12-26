//! Serves a directory on localhost: serve <directory> <port>

const std = @import("std");
const Io = std.Io;

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len != 3) return error.Usage;
    const root = try Io.Dir.cwd().openDir(io, args[1], .{});
    const port = try std.fmt.parseInt(u16, args[2], 10);
    const address: Io.net.IpAddress = .{ .ip4 = .loopback(port) };
    var listener = try address.listen(io, .{ .reuse_address = true });
    defer listener.deinit(io);
    var tasks: Io.Group = .init;
    defer tasks.cancel(io);
    std.debug.print("Calaca Quest is on http://localhost:{d}/ (Ctrl+C to stop)\n", .{port});
    while (true) {
        const stream = try listener.accept(io);
        // Browsers open spare connections, so each needs its own task.
        tasks.concurrent(io, serve, .{ io, init.gpa, root, stream }) catch stream.close(io);
    }
}

fn serve(io: Io, gpa: std.mem.Allocator, root: Io.Dir, stream: Io.net.Stream) Io.Cancelable!void {
    defer stream.close(io);
    var in_buffer: [16 * 1024]u8 = undefined;
    var out_buffer: [16 * 1024]u8 = undefined;
    var reader = stream.reader(io, &in_buffer);
    var writer = stream.writer(io, &out_buffer);
    var http: std.http.Server = .init(&reader.interface, &writer.interface);
    while (true) {
        var request = http.receiveHead() catch return;
        respond(io, gpa, root, &request) catch return;
        if (!request.head.keep_alive) return;
    }
}

fn respond(io: Io, gpa: std.mem.Allocator, root: Io.Dir, request: *std.http.Server.Request) !void {
    const end = std.mem.indexOfScalar(u8, request.head.target, '?') orelse request.head.target.len;
    var path = std.mem.trimStart(u8, request.head.target[0..end], "/");
    if (path.len == 0) path = "index.html";
    // The site is flat, so no request needs to name a directory.
    if (std.mem.indexOfAny(u8, path, "/\\") != null or std.mem.startsWith(u8, path, ".")) return request.respond("", .{ .status = .not_found });
    const data = root.readFileAlloc(io, path, gpa, .limited(64 << 20)) catch return request.respond("not found\n", .{ .status = .not_found });
    defer gpa.free(data);
    const kind = if (std.mem.endsWith(u8, path, ".html")) "text/html; charset=utf-8" else if (std.mem.endsWith(u8, path, ".js")) "text/javascript; charset=utf-8" else if (std.mem.endsWith(u8, path, ".wasm")) "application/wasm" else "application/octet-stream";
    try request.respond(data, .{ .extra_headers = &.{ .{ .name = "content-type", .value = kind }, .{ .name = "cache-control", .value = "no-store" } } });
}
