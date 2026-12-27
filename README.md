# Calaca Quest

A Mexican street game in the spirit of an open city: a skeleton runs, jumps and fights through five cities to finish each mission and find the coins. It runs in
the browser with WebGPU, and is written in Zig with [zenity](https://github.com/dbrrt/zenity) as its 3D engine.
Every model, texture and sound is made in code; the only asset is a font.

**[Play in the browser](https://dbrrt.github.io/calaca-quest/)**

![The title screen: a skeleton in a charro hat waves in a Guanajuato street](docs/images/title.jpg)

- **Guanajuato**, **Oaxaca**, **Ciudad de México**, **Puebla** and **Taxco**, each a level with its own mission
- Four skeletons to choose from: Charro, Catrina, Ranchero and Nina, and townsfolk in the streets
- Houses, cantinas and a church to enter, and stairs up to roofs
- Piñatas that charge, cacti that throw prickly pears, and a bull that guards each arch

Each city asks for the mayor's precious shovel, coins and the bull; later cities also ask for a visit to the church.
Tab opens a map of the streets and the coins still out there. Finish the mission to open
the arch of marigolds that leads to the next city. Lanterns and flowers mark the houses that are open. Bread of
the dead heals.

| | |
|---|---|
| ![Guanajuato from above: coloured houses around a plaza, with papel picado in the streets](docs/images/guanajuato_above.jpg) | ![The skeleton running down a Guanajuato street under papel picado](docs/images/guanajuato_street.jpg) |
| Guanajuato, in the late afternoon | Coins, hearts, and a street of colour |
| ![Oaxaca at night, with coins on the cobbles and lit windows](docs/images/oaxaca_street.jpg) | ![The marigold arch open in Oaxaca, with candles along the path](docs/images/oaxaca_arch.jpg) |
| Oaxaca, on the night of the dead | Finish the mission to open the arch |
| ![Ciudad de México at sunset, with the skeleton on a street of candles](docs/images/mexico_street.jpg) | ![The plaza of Ciudad de México at sunset, volcanoes behind the marigold arch](docs/images/mexico_plaza.jpg) |
| Ciudad de México, at sunset | The plaza, under the volcanoes |

| | |
|---|---|
| ![The skeleton swinging a guitar at a charging piñata](docs/images/fight.jpg) | ![Inside the church in Guanajuato, walking toward the altar](docs/images/church.jpg) |
| Piñatas charge; the guitar is the answer | Lanterns mark the houses and the church that are open |
| ![Ciudad de México from above at sunset](docs/images/mexico_above.jpg) | ![The skeleton collapsed in the street: ¡Ay, mis huesos!](docs/images/bones.jpg) |
| Roofs, stairs, and the whole city | Lose the last heart and the bones fall apart |

## The skeleton

The hero is a handful of stiff bones, with ivory, cloth, leather and felt painted in code. A few angles make the dance, the run, the jump and the swing of the guitar.

| | |
|---|---|
| ![The skeleton dancing on the title screen](docs/images/dance.gif) | ![The skeleton running, guitar on its back](docs/images/run.gif) |
| Dance | Run |
| ![The skeleton jumping, arms up](docs/images/jump.gif) | ![The skeleton swinging the guitar](docs/images/strike.gif) |
| Jump, and again in the air | Swing the guitar |

## Play

Needs [Zig](https://ziglang.org) 0.17.1 and a browser with WebGPU.

```sh
zig build serve -Doptimize=ReleaseFast     # then open http://localhost:8080
```

With [just](https://just.systems), `just play` does the same, and `just play 9000` uses another port, as does
`-Dport=<number>`. `zig build -Doptimize=ReleaseFast` puts the site into `zig-out/web`, for any
web server.

| | Keyboard and mouse | Gamepad | Touch |
|---|---|---|---|
| Move | WASD or arrows | left stick | left half of the screen |
| Look | mouse, or Q and E | right stick | right half |
| Run | Right click or Shift | right trigger or shoulder | push further |
| Jump, and again in the air | Space | A | Jump |
| Swing the guitar | click, J or F | X or B | Hit |
| Choose a skeleton | A and D on the title | | tap the sides |
| Map | Tab | | tap the small map |
| Pause, sound | P or Escape, M; Left and Right set the volume | Start | |

You can also jump on enemies, and bat prickly pears away with the guitar. A bull that runs into a wall is dizzy
for a while.

## Change it

| File | What is in it |
|---|---|
| [src/cities.zig](src/cities.zig) | the cities as maps of letters, with their colours and light: the place to start |
| [src/City.zig](src/City.zig) | builds houses, church, plaza and horizon from a map |
| [src/Game.zig](src/Game.zig) | the rules, enemies and camera; knows nothing about browsers |
| [src/calaca.zig](src/calaca.zig), [src/foes.zig](src/foes.zig) | bones and how they move, and enemies |
| [src/sounds.zig](src/sounds.zig), [src/textures.zig](src/textures.zig) | the tune, the other sounds, and textures |
| [src/hud.zig](src/hud.zig), [src/main.zig](src/main.zig) | words over the picture; keys, fingers and WebGPU |

```sh
zig build test -Doptimize=ReleaseSafe            # plays every city too, without a browser
zig build shots -Doptimize=ReleaseFast -- oaxaca # draws scenes into shots/ on the CPU; all without a name
```

In the browser's console, `calaca.exports.calaca_visit(1, true)` goes to the second city and opens its arch.

The font is [Lilita One](assets/LilitaOne-OFL.txt) by Juan Montoreano, under the SIL Open Font License.

## License

Calaca Quest is copyright 2026 David Barrat and licensed under the [GNU General Public License v3.0](LICENSE).
The font stays under the SIL Open Font License. [zenity](https://github.com/dbrrt/zenity) is Apache-2.0.
