//! Small tools for building meshes out of coloured parts.

const std = @import("std");
const zenity = @import("zenity");
const Allocator = std.mem.Allocator;
const Vec3 = zenity.Vec3;
const Quat = zenity.Quat;
const Mesh = zenity.Mesh;
const Vertex = zenity.Vertex;

/// A place and a direction to build in.
pub const Frame = struct {
    p: Vec3 = .zero,
    q: Quat = .identity,

    pub fn at(f: Frame, offset: Vec3) Frame {
        return .{ .p = f.point(offset), .q = f.q };
    }

    pub fn turned(f: Frame, q: Quat) Frame {
        return .{ .p = f.p, .q = f.q.mul(q) };
    }

    pub fn point(f: Frame, v: Vec3) Vec3 {
        return f.p.add(f.q.rotate(v));
    }

    pub fn transform(f: Frame) zenity.Transform {
        return .{ .translation = f.p, .rotation = f.q };
    }
};

pub fn rotX(a: f32) Quat {
    return .fromAxisAngle(.init(1, 0, 0), a);
}
pub fn rotY(a: f32) Quat {
    return .fromAxisAngle(.init(0, 1, 0), a);
}
pub fn rotZ(a: f32) Quat {
    return .fromAxisAngle(.init(0, 0, 1), a);
}

/// Linear light from an ordinary colour such as 0xff8800.
pub fn hex(comptime c: u24) Vec3 {
    return comptime .init(channel(c >> 16), channel(c >> 8 & 0xff), channel(c & 0xff));
}

fn channel(comptime v: u24) f32 {
    @setEvalBranchQuota(10000);
    const s = @as(f64, @floatFromInt(v)) / 255;
    return if (s <= 0.04045) @floatCast(s / 12.92) else @floatCast(std.math.pow(f64, (s + 0.055) / 1.055, 2.4));
}

fn bytes(c: Vec3) [4]u8 {
    const v = c.max(.zero).min(.one).scale(255);
    return .{ @intFromFloat(@round(v.x)), @intFromFloat(@round(v.y)), @intFromFloat(@round(v.z)), 255 };
}

pub const Builder = struct {
    gpa: Allocator,
    vertices: std.ArrayList(Vertex) = .empty,
    triangles: std.ArrayList([3]u32) = .empty,
    /// How many metres a texture covers.
    tile: f32 = 1,

    /// A box around `center` in `f`. Its texture continues from box to box in the same frame.
    pub fn box(b: *Builder, f: Frame, center: Vec3, half: Vec3, color: Vec3) !void {
        const first: u32 = @intCast(b.vertices.items.len);
        const c = bytes(color);
        for (zenity.meshes.cube.vertices) |v| {
            const p = center.add(v.position.mul(half).scale(2));
            const n = v.normal;
            const uv: [2]f32 = if (@abs(n.y) > 0.5) .{ p.x, p.z } else if (@abs(n.x) > 0.5) .{ -n.x * p.z, -p.y } else .{ n.z * p.x, -p.y };
            try b.vertices.append(b.gpa, .{
                .position = f.point(p),
                .normal = f.q.rotate(n),
                .uv = .{ uv[0] / b.tile, uv[1] / b.tile },
                .color = c,
            });
        }
        for (zenity.meshes.cube.triangles) |t| try b.triangles.append(b.gpa, .{ first + t[0], first + t[1], first + t[2] });
    }

    /// A copy of `mesh`, tinted.
    pub fn add(b: *Builder, f: Frame, mesh: Mesh, offset: Vec3, scale: Vec3, color: Vec3) !void {
        const first: u32 = @intCast(b.vertices.items.len);
        const c = bytes(color);
        for (mesh.vertices) |v| {
            try b.vertices.append(b.gpa, .{
                .position = f.point(offset.add(v.position.mul(scale))),
                .normal = f.q.rotate(Vec3.init(v.normal.x / scale.x, v.normal.y / scale.y, v.normal.z / scale.z).normalize()),
                .uv = v.uv,
                .color = c,
            });
        }
        for (mesh.triangles) |t| try b.triangles.append(b.gpa, .{ first + t[0], first + t[1], first + t[2] });
    }

    /// Like `add`, but frees the mesh, for shapes made on the spot.
    pub fn take(b: *Builder, f: Frame, mesh: Mesh, offset: Vec3, scale: Vec3, color: Vec3) !void {
        defer mesh.deinit(b.gpa);
        try b.add(f, mesh, offset, scale, color);
    }

    pub fn finish(b: *Builder) !Mesh {
        const vertices = try b.vertices.toOwnedSlice(b.gpa);
        errdefer b.gpa.free(vertices);
        return .{ .vertices = vertices, .triangles = try b.triangles.toOwnedSlice(b.gpa) };
    }
};
