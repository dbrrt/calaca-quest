//! Every sound of the game, worked out when it starts. The tune is a waltz for guitar and trumpets.

const std = @import("std");
const zenity = @import("zenity");
const Allocator = std.mem.Allocator;
const Sound = zenity.Sound;

const rate = 22050;

pub const Name = enum { coin, jump, swing, hit, burst, hurt, throw, heal, snort, open, door, step, music };
pub const Set = std.EnumArray(Name, Sound);

pub fn make(gpa: Allocator) !Set {
    var out: Set = .initUndefined();
    const lengths: std.EnumArray(Name, f32) = .init(.{ .coin = 0.35, .jump = 0.22, .swing = 0.2, .hit = 0.18, .burst = 0.6, .hurt = 0.4, .throw = 0.2, .heal = 0.6, .snort = 0.7, .open = 1.8, .door = 0.45, .step = 0.06, .music = 0 });
    for (std.enums.values(Name)) |name| {
        if (name == .music) {
            out.set(name, try music(gpa));
            continue;
        }
        const samples = try gpa.alloc(f32, @intFromFloat(lengths.get(name) * rate));
        var prng: std.Random.DefaultPrng = .init(1);
        const random = prng.random();
        var phase: f32 = 0;
        var low: f32 = 0;
        for (samples, 0..) |*s, i| {
            const t = @as(f32, @floatFromInt(i)) / rate;
            const left = 1 - t / lengths.get(name);
            const noise = random.float(f32) * 2 - 1;
            const pitch: f32 = switch (name) {
                .coin => if (t < 0.07) 1318 else 1976,
                .jump => 260 + 1600 * t,
                .hit => 190 - 500 * t,
                .hurt => 420 - 700 * t,
                .throw => 700 - 1800 * t,
                .heal => ([_]f32{ 523, 659, 784, 1047, 1047 })[@min(4, @as(usize, @intFromFloat(t / 0.1)))],
                .snort => 75 + 25 * @sin(t * 60),
                .open => ([_]f32{ 392, 523, 659, 784, 659, 784, 1047, 1047, 1047, 1047, 1047, 1047, 1047, 1047, 1047 })[@min(14, @as(usize, @intFromFloat(t / 0.12)))],
                .door => 110 + 60 * @sin(t * 21),
                else => 100,
            };
            phase += pitch / rate;
            phase -= @floor(phase);
            const sine = @sin(phase * std.math.tau);
            const saw = 2 * phase - 1;
            const cut: f32 = switch (name) {
                .swing => 0.08 + 0.5 * @sin(t / 0.2 * std.math.pi),
                .burst => 0.5 * left,
                .snort => 0.12,
                .step => 0.25,
                else => 0.3,
            };
            low += (noise - low) * cut;
            s.* = switch (name) {
                .coin => 0.35 * left * left * (sine + 0.3 * @sin(phase * 2 * std.math.tau)),
                .jump => 0.3 * left * sine,
                .swing => 0.7 * low * left,
                .hit => left * left * (0.6 * sine + 0.6 * low),
                // Clay and sweets.
                .burst => 0.9 * low * left * left + 0.25 * left * left * noise * (if (random.float(f32) < 0.02) @as(f32, 3) else 0),
                .hurt => 0.35 * left * (saw * 0.6 + sine * 0.4),
                .throw => 0.25 * left * sine,
                .heal => 0.28 * left * sine,
                .snort => left * (0.5 * saw * 0.5 + 0.9 * low),
                .open => 0.22 * @min(1, left * 2) * brass(phase),
                .door => 0.18 * left * saw * @abs(@sin(t * 90)),
                .step => 0.35 * left * low,
                .music => unreachable,
            };
        }
        out.set(name, .{ .rate = rate, .channels = 1, .samples = samples });
    }
    return out;
}

fn brass(phase: f32) f32 {
    var sum: f32 = 0;
    for ([_]f32{ 1, 0.7, 0.5, 0.3, 0.18 }, 1..) |weight, n| sum += weight * @sin(phase * std.math.tau * @as(f32, @floatFromInt(n)));
    return sum * 0.5;
}

const beat = 0.34;

fn frequency(note: f32) f32 {
    return 440 * std.math.pow(f32, 2, (note - 69) / 12);
}

/// A string, as noise that goes round and round and gets softer.
fn pluck(out: []f32, start: f32, note: f32, volume: f32, length: f32, random: std.Random) void {
    var line: [400]f32 = undefined;
    const n: usize = @min(line.len, @as(usize, @intFromFloat(rate / frequency(note))));
    var before: f32 = 0;
    for (line[0..n]) |*v| {
        before += (random.float(f32) * 2 - 1 - before) * 0.6;
        v.* = before;
    }
    const first: usize = @intFromFloat(start * rate);
    const count: usize = @intFromFloat(length * rate);
    for (0..count) |i| {
        const k = i % n;
        const v = line[k];
        line[k] = 0.4985 * (v + line[(k + 1) % n]);
        const fade = 1 - @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(count));
        out[(first + i) % out.len] += v * volume * @min(1, fade * 6);
    }
}

fn trumpet(out: []f32, start: f32, note: f32, volume: f32, length: f32) void {
    const first: usize = @intFromFloat(start * rate);
    const count: usize = @intFromFloat(length * rate);
    var phase: f32 = 0;
    for (0..count) |i| {
        const t = @as(f32, @floatFromInt(i)) / rate;
        const vibrato = 1 + 0.006 * @min(1, t * 3) * @sin(t * 36);
        phase += frequency(note) * vibrato / rate;
        phase -= @floor(phase);
        const shape = @min(1, t / 0.025) * @min(1, (length - t) / 0.05) * (0.75 + 0.25 * @exp(-t * 9));
        out[(first + i) % out.len] += brass(phase) * volume * shape;
    }
}

const Chord = struct { bass: [2]f32, notes: [3]f32 };
const g: Chord = .{ .bass = .{ 43, 38 }, .notes = .{ 55, 59, 62 } };
const d7: Chord = .{ .bass = .{ 38, 45 }, .notes = .{ 54, 57, 60 } };
const c: Chord = .{ .bass = .{ 48, 43 }, .notes = .{ 55, 60, 64 } };
const e: Chord = .{ .bass = .{ 40, 47 }, .notes = .{ 55, 59, 64 } };

const chords = [_]Chord{ g, g, d7, d7, d7, d7, g, g, g, e, c, c, g, d7, g, g };

/// Pitch and beats, with 0 for a rest. The lower trumpet follows a third below.
const melody = [_][2]f32{
    .{ 71, 1 },   .{ 74, 1 },   .{ 79, 1 }, .{ 78, 1.5 }, .{ 76, 0.5 }, .{ 74, 1 },
    .{ 72, 2 },   .{ 69, 1 },   .{ 66, 2 }, .{ 0, 1 },    .{ 69, 1 },   .{ 72, 1 },
    .{ 78, 1 },   .{ 76, 1.5 }, .{ 74, 0.5 }, .{ 72, 1 }, .{ 74, 2 },   .{ 71, 1 },
    .{ 67, 2 },   .{ 0, 1 },    .{ 79, 1 }, .{ 79, 0.5 }, .{ 81, 0.5 }, .{ 83, 1 },
    .{ 79, 2 },   .{ 76, 1 },   .{ 76, 1 }, .{ 77, 0.5 }, .{ 76, 0.5 }, .{ 74, 1 },
    .{ 72, 2 },   .{ 76, 1 },   .{ 74, 1 }, .{ 71, 1 },   .{ 67, 1 },   .{ 69, 1 },
    .{ 72, 1 },   .{ 66, 1 },   .{ 67, 3 }, .{ 0, 3 },
};

/// Down to the next note of the scale of G, twice.
fn thirdBelow(note: f32) f32 {
    var n: i32 = @intFromFloat(note);
    for (0..2) |_| {
        n -= 1;
        while (std.mem.indexOfScalar(i32, &.{ 0, 2, 4, 6, 7, 9, 11 }, @mod(n, 12)) == null) n -= 1;
    }
    return @floatFromInt(n);
}

fn music(gpa: Allocator) !Sound {
    // Twice round: trumpets the first time, and a guitar the second.
    const bars = chords.len * 2;
    const samples = try gpa.alloc(f32, @intFromFloat(@as(f32, bars * 3) * beat * rate));
    @memset(samples, 0);
    var prng: std.Random.DefaultPrng = .init(5);
    const random = prng.random();
    for (0..bars) |bar| {
        const chord = chords[bar % chords.len];
        const start = @as(f32, @floatFromInt(bar * 3)) * beat;
        pluck(samples, start, chord.bass[bar % 2], 0.8, 0.9, random);
        for ([_]f32{ 1, 2 }) |b| for (chord.notes, 0..) |note, i| {
            pluck(samples, start + (b + 0.012 * @as(f32, @floatFromInt(i))) * beat, note, 0.24, 0.35, random);
        };
    }
    for (0..2) |round| {
        var at: f32 = @as(f32, @floatFromInt(round * chords.len * 3)) * beat;
        for (melody) |m| {
            const length = m[1] * beat;
            if (m[0] > 0) {
                if (round == 0) {
                    trumpet(samples, at, m[0], 0.105, length * 0.92);
                    trumpet(samples, at, thirdBelow(m[0]), 0.07, length * 0.92);
                } else {
                    pluck(samples, at, m[0], 0.55, length + 0.4, random);
                    pluck(samples, at + 0.02, thirdBelow(m[0]), 0.35, length + 0.4, random);
                }
            }
            at += length;
        }
    }
    for (samples) |*s| s.* = std.math.clamp(s.* * 0.8, -1, 1);
    return .{ .rate = rate, .channels = 1, .samples = samples };
}

test "the melody is as long as its chords, and nothing is louder than it may be" {
    var beats: f32 = 0;
    for (melody) |m| beats += m[1];
    try std.testing.expectEqual(chords.len * 3, beats);
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const set = try make(arena.allocator());
    for (std.enums.values(Name)) |name| {
        try set.get(name).validate();
        for (set.get(name).samples) |s| try std.testing.expect(@abs(s) <= 1.6);
    }
}
