const std = @import("std");
const vm = @import("vm");
const programs = @import("programs");

const c = @cImport({
    @cInclude("raylib.h");
});

// Teclas do teclado físico para cada tecla do CHIP-8 (0x0..0xF)
const keymap = [16][]const c_int{
    &.{ c.KEY_KP_0, c.KEY_ZERO },
    &.{ c.KEY_KP_1, c.KEY_ONE },
    &.{ c.KEY_KP_2, c.KEY_TWO },
    &.{ c.KEY_KP_3, c.KEY_THREE },
    &.{ c.KEY_KP_4, c.KEY_FOUR },
    &.{ c.KEY_KP_5, c.KEY_FIVE },
    &.{ c.KEY_KP_6, c.KEY_SIX },
    &.{ c.KEY_KP_7, c.KEY_SEVEN },
    &.{ c.KEY_KP_8, c.KEY_EIGHT },
    &.{ c.KEY_KP_9, c.KEY_NINE },
    &.{c.KEY_KP_ADD}, // A: +
    &.{ c.KEY_KP_ENTER, c.KEY_ENTER }, // B: =
    &.{ c.KEY_Q, c.KEY_KP_SUBTRACT, c.KEY_MINUS }, // C: -
    &.{ c.KEY_W, c.KEY_KP_MULTIPLY }, // D: *
    &.{ c.KEY_E, c.KEY_KP_DIVIDE, c.KEY_SLASH }, // E: /
    &.{ c.KEY_R, c.KEY_BACKSPACE }, // F: limpar
};

const cell_pix = 12;
const screen_w = 64 * cell_pix;
const screen_h = 32 * cell_pix;
const bar_h = 40;

// Bem acima dos 15 de antes: nenhuma aplicação é jogo, e assim um redesenho
// completo (ex.: MM:SS do cronômetro) cabe num único frame, sem piscar.
const cycles_per_frame = 100;

const accent = c.Color{ .r = 80, .g = 200, .b = 120, .a = 255 };
const dim = c.Color{ .r = 140, .g = 140, .b = 140, .a = 255 };

fn anyDown(keys: []const c_int) bool {
    for (keys) |k| {
        if (c.IsKeyDown(k)) return true;
    }
    return false;
}

fn drawMenu(selected: usize) void {
    c.DrawText("CHIP-8", 40, 30, 40, c.WHITE);
    c.DrawText("Escolha uma aplicacao", 40, 76, 20, dim);

    for (programs.apps, 0..) |app, i| {
        const y: c_int = 120 + @as(c_int, @intCast(i)) * 44;
        if (i == selected) {
            c.DrawRectangle(30, y - 6, screen_w - 60, 36, accent);
        }
        const color = if (i == selected) c.BLACK else c.WHITE;
        c.DrawText(c.TextFormat("%d. %s", @as(c_int, @intCast(i + 1)), app.name.ptr), 44, y, 24, color);
    }

    const app = programs.apps[selected];
    c.DrawText(app.description.ptr, 40, screen_h - 10, 18, c.WHITE);
    c.DrawText("Cima/Baixo escolhe   Enter ou 1-4 abre   Esc sai", 40, screen_h + 16, 18, dim);
}

fn drawHelpBar(app: programs.App) void {
    c.DrawRectangle(0, screen_h, screen_w, bar_h, c.Color{ .r = 30, .g = 30, .b = 30, .a = 255 });
    c.DrawText(app.name.ptr, 12, screen_h + 11, 18, accent);
    c.DrawText(c.TextFormat("%s   Esc menu", app.help.ptr), 170, screen_h + 11, 18, c.WHITE);
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;

    var seed: u64 = undefined;
    io.random(std.mem.asBytes(&seed));
    var prng = std.Random.DefaultPrng.init(seed);
    const random = prng.random();

    var keypad: vm.Keypad = .{ .keys = @splat(false) };
    var display: vm.Display = undefined;
    display.clear();
    var memory: vm.Memory = undefined;

    c.InitWindow(screen_w, screen_h + bar_h, "CHIP-8");
    defer c.CloseWindow();
    c.SetExitKey(c.KEY_NULL); // Esc volta ao menu em vez de fechar

    c.InitAudioDevice();
    defer c.CloseAudioDevice();

    const sound = c.LoadSound("res/tone.wav");
    defer c.UnloadSound(sound);

    c.SetTargetFPS(60);

    var running: ?usize = null; // índice da aplicação aberta; null = menu
    var selected: usize = 0;
    // teclas que estavam apertadas ao abrir a aplicação ficam ignoradas até serem soltas
    var blocked: [16]bool = @splat(false);

    while (!c.WindowShouldClose()) {
        if (running != null) {
            if (c.IsKeyPressed(c.KEY_ESCAPE)) {
                running = null;
                c.StopSound(sound);
            } else {
                for (keymap, 0..) |keys, i| {
                    const down = anyDown(keys);
                    if (!down) blocked[i] = false;
                    keypad.keys[i] = down and !blocked[i];
                }

                for (0..cycles_per_frame) |_| {
                    try memory.step(random, &memory, &display, &keypad);
                }

                if (memory.st > 0) {
                    if (!c.IsSoundPlaying(sound)) c.PlaySound(sound);
                } else if (c.IsSoundPlaying(sound)) {
                    c.StopSound(sound);
                }

                memory.tickTimers();
            }
        } else {
            if (c.IsKeyPressed(c.KEY_ESCAPE)) break;
            const n = programs.apps.len;
            if (c.IsKeyPressed(c.KEY_DOWN)) selected = (selected + 1) % n;
            if (c.IsKeyPressed(c.KEY_UP)) selected = (selected + n - 1) % n;

            var launch = c.IsKeyPressed(c.KEY_ENTER) or c.IsKeyPressed(c.KEY_KP_ENTER);
            for (0..n) |i| {
                const ci: c_int = @intCast(i);
                if (c.IsKeyPressed(c.KEY_ONE + ci) or c.IsKeyPressed(c.KEY_KP_1 + ci)) {
                    selected = i;
                    launch = true;
                }
            }

            if (launch) {
                try memory.loadProgram(programs.apps[selected].rom);
                display.clear();
                for (keymap, 0..) |keys, i| blocked[i] = anyDown(keys);
                running = selected;
            }
        }

        c.BeginDrawing();
        defer c.EndDrawing();

        c.ClearBackground(c.BLACK);

        if (running) |current| {
            for (0..32) |y| {
                for (0..64) |x| {
                    if (display.pixels[y][x] != 1) continue;
                    c.DrawRectangle(
                        @intCast(x * cell_pix),
                        @intCast(y * cell_pix),
                        cell_pix,
                        cell_pix,
                        c.WHITE,
                    );
                }
            }
            drawHelpBar(programs.apps[current]);
        } else {
            drawMenu(selected);
        }
    }
}
