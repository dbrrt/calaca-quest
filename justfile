# List the recipes
default:
    @just --list

# Build the game and serve it on http://localhost:<port>
play port="8080":
    zig build serve -Doptimize=ReleaseFast -Dport={{port}}
