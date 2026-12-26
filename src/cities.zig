//! The cities as data: a map to walk through and the light and colours of each.
//!
//! A map has one letter for each lot of `City.cell` metres; the top is north.
//!
//!   #  house, closed          H  house to enter        S  house with stairs to its roof
//!   Cc/cc  church, two lots wide and deep, that opens to the south
//!   .  street                 o  street with coins     M  market stall
//!   P  plaza                  T  tree                  K  bandstand      F  fountain
//!   A  arch to the next city  @  start
//!   B  burro piñata           N  nopal                 G  the bull

const std = @import("std");
const zenity = @import("zenity");
const geo = @import("geo.zig");
const Vec3 = zenity.Vec3;
const hex = geo.hex;

pub const Horizon = enum { hills, mountains, metropolis };

pub const Theme = struct {
    name: []const u8,
    greeting: []const u8,
    map: []const []const u8,
    /// How many coins open the arch.
    goal: u32,
    horizon: Horizon,

    walls: []const Vec3,
    trims: []const Vec3,
    church: Vec3,
    dome: Vec3,
    leaves: Vec3,
    /// The most floors a house has.
    floors: u32,
    /// The share of windows with light in them.
    lit: f32,

    to_sun: Vec3,
    sun: Vec3,
    ambient: Vec3,
    ambient_ground: Vec3,
    zenith: Vec3,
    /// A little above the horizon.
    middle: Vec3,
    haze: Vec3,
    /// From 0 to 1.
    stars: f32,
    clouds: f32,
    fog: f32,
    exposure: f32,
    /// How strong lamps in the street are.
    lamps: f32,
};

pub const all = [_]Theme{ guanajuato, oaxaca, mexico };

const guanajuato: Theme = .{
    .name = "Guanajuato",
    .greeting = "A city of colours, in the late afternoon",
    .map = &.{
        "#H#S#Cc#H#S##",
        "H.o..cc..B.o#",
        "#.H#PPPPP#H.H",
        "#B##TPAPT##.#",
        "H.o.PPKPG.oN#",
        "#BSHTPPPT#S.#",
        "#.##PPFPP##.H",
        "H.oM..o..M.o#",
        "#.H#S#.#H##.#",
        "#N##H#.##S#.H",
        "H..o..@..oB.#",
        "##H##S#H##H##",
    },
    .goal = 40,
    .horizon = .hills,
    .walls = &.{ hex(0xe8a33d), hex(0xd9583b), hex(0xe27d9b), hex(0x4f9fb5), hex(0xf0cf65), hex(0x86b26a), hex(0xc94f6d), hex(0xef8a4c), hex(0x7f74b8) },
    .trims = &.{ hex(0xfff3dc), hex(0x7a2e1d), hex(0x2d4a63) },
    .church = hex(0xf2bf4a),
    .dome = hex(0xb23b2c),
    .leaves = hex(0x4f7d33),
    .floors = 3,
    .lit = 0.15,
    .to_sun = .init(-0.62, 0.55, 0.5),
    .sun = .init(2.7, 2.15, 1.5),
    .ambient = .init(0.46, 0.5, 0.64),
    .ambient_ground = .init(0.4, 0.3, 0.22),
    .zenith = .init(0.05, 0.3, 0.9),
    .middle = .init(0.42, 0.72, 1.05),
    .haze = hex(0xf3d9b0),
    .stars = 0,
    .clouds = 0.6,
    .fog = 0.0035,
    .exposure = 0.92,
    .lamps = 0,
};

const oaxaca: Theme = .{
    .name = "Oaxaca",
    .greeting = "Noche de Muertos: follow the marigolds",
    .map = &.{
        "##H#S##H##S##",
        "#o..B.o..N.oH",
        "H.#H#.S#H#H.#",
        "#.S##o##PPP.#",
        "#N..o.M.PKPo#",
        "H.H#S.H#TFT.H",
        "#o##H.##PGP.#",
        "#.PPPPP#.o.B#",
        "H.PTATP#H.#.H",
        "#oPPPPP##.S.#",
        "#.#Cc#H#So#.#",
        "H.#cc#o..B..H",
        "#..PP...@.oN#",
        "##H##S#H##H##",
    },
    .goal = 45,
    .horizon = .mountains,
    .walls = &.{ hex(0xc7683f), hex(0x3f7d7a), hex(0xd9a441), hex(0xa94438), hex(0x5a7fae), hex(0xd8c39a), hex(0x9a5a86) },
    .trims = &.{ hex(0xf5e6c8), hex(0x3b2a20), hex(0xc79a3a) },
    .church = hex(0xb9c2a0),
    .dome = hex(0xc88a3c),
    .leaves = hex(0x3d6b3a),
    .floors = 2,
    .lit = 0.7,
    .to_sun = .init(0.5, 0.62, 0.42),
    .sun = .init(0.42, 0.55, 0.95),
    .ambient = .init(0.17, 0.19, 0.36),
    .ambient_ground = .init(0.16, 0.1, 0.1),
    .zenith = .init(0.006, 0.01, 0.045),
    .middle = .init(0.035, 0.03, 0.1),
    .haze = .init(0.07, 0.045, 0.12),
    .stars = 1,
    .clouds = 0.12,
    .fog = 0.006,
    .exposure = 1.25,
    .lamps = 1,
};

const mexico: Theme = .{
    .name = "Ciudad de México",
    .greeting = "Sunset over the Zócalo, between the volcanoes",
    .map = &.{
        "#S#H##CcS#H#H##",
        "H.oB..cco..N.o#",
        "#.#H.PPPP.#H#.H",
        "S.##PTPPTP##S.#",
        "#oN.PPAPPP.Mo.#",
        "H.S#PPPPPP#H#.#",
        "#.##PTKPTP#S#BH",
        "#B.oPPPPPP.o..#",
        "H.H#PFGPFP##H.#",
        "#.#S.PPPP.H#S.H",
        "#o..M.o..B..o.#",
        "S.H##H#.#S#H#.#",
        "#.oN...@..oB..H",
        "##H#S##H#H##S##",
    },
    .goal = 50,
    .horizon = .metropolis,
    .walls = &.{ hex(0xb5483a), hex(0xd8c8a8), hex(0xe0a05a), hex(0x8e4a4a), hex(0xc9b48e), hex(0xd97a6a), hex(0x6f93a8) },
    .trims = &.{ hex(0xf2ead8), hex(0xcfc3a5) },
    .church = hex(0xc9b8a0),
    .dome = hex(0xd9a530),
    .leaves = hex(0x8a5cc0),
    .floors = 3,
    .lit = 0.45,
    .to_sun = .init(0.72, 0.3, 0.55),
    .sun = .init(2.7, 1.35, 0.75),
    .ambient = .init(0.4, 0.34, 0.58),
    .ambient_ground = .init(0.33, 0.2, 0.2),
    .zenith = hex(0x4a4c9a),
    .middle = .init(0.95, 0.36, 0.34),
    .haze = hex(0xff9c6b),
    .stars = 0.12,
    .clouds = 1,
    .fog = 0.004,
    .exposure = 0.98,
    .lamps = 0.6,
};
