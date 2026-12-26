//! Runs every n-th test, so that several processes share the work: test <part> <parts>

const std = @import("std");
const builtin = @import("builtin");

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const part = try std.fmt.parseInt(usize, args[1], 10);
    const parts = try std.fmt.parseInt(usize, args[2], 10);
    var failed: usize = 0;
    for (builtin.test_functions, 0..) |t, i| {
        if (i % parts != part) continue;
        std.testing.allocator_instance = .init(std.heap.page_allocator, .{});
        if (t.func()) |_| {} else |err| {
            failed += 1;
            std.debug.print("FAIL {s}: {t}\n", .{ t.name, err });
            if (@errorReturnTrace()) |trace| std.debug.dumpErrorReturnTrace(trace);
        }
        if (std.testing.allocator_instance.deinit() != 0) {
            failed += 1;
            std.debug.print("FAIL {s}: leaks memory\n", .{t.name});
        }
    }
    if (failed > 0) std.process.exit(1);
}
