//! Aplicações CHIP-8 embutidas no runtime (nenhum jogo).
//!
//! Os programas são escritos com um mini-assembler que roda em comptime:
//! cada instrução é um `Item`, labels são resolvidos para endereços e
//! `assemble` devolve os bytes prontos para `Memory.loadProgram`.
//!
//! Teclado hexadecimal do CHIP-8 usado pelas aplicações:
//!   0-9 dígitos | A '+' | B '=' / Enter | C '-' | D '*' | E '/' | F limpar

const std = @import("std");
const vm = @import("vm");

pub const App = struct {
    name: [:0]const u8,
    description: [:0]const u8,
    help: [:0]const u8,
    rom: []const u8,
};

pub const apps = [_]App{
    .{
        .name = "Calculadora",
        .description = "Ate 3 digitos (0-255): soma, subtracao, multiplicacao e divisao.",
        .help = "0-9 num  + - * / op  Enter =  Backspace limpa",
        .rom = &calculator,
    },
    .{
        .name = "Cronometro",
        .description = "Conta minutos e segundos (MM:SS). Apita a cada minuto.",
        .help = "Enter inicia/pausa  Backspace zera",
        .rom = &stopwatch,
    },
    .{
        .name = "Temporizador",
        .description = "Contagem regressiva de ate 255 segundos com alarme no fim.",
        .help = "0-9 segundos  Enter inicia  Backspace cancela",
        .rom = &timer,
    },
    .{
        .name = "Conversor",
        .description = "Converte decimal (0-255) para hexadecimal e binario.",
        .help = "0-9 num  Enter converte  Backspace limpa",
        .rom = &converter,
    },
};

// ---------------------------------------------------------------------------
// Mini-assembler
// ---------------------------------------------------------------------------

pub const Item = union(enum) {
    label: []const u8,
    op: u16,
    /// opcode cujo nnn é o endereço de um label (JP, CALL, LD I)
    addr: struct { op: u16, target: []const u8 },
    data: []const u8,

    fn size(self: Item) usize {
        return switch (self) {
            .label => 0,
            .op, .addr => 2,
            .data => |d| d.len,
        };
    }
};

fn assembledSize(comptime items: []const Item) usize {
    var n: usize = 0;
    for (items) |it| n += it.size();
    return n;
}

fn labelAddr(comptime items: []const Item, comptime name: []const u8) u12 {
    var addr: usize = vm.program_load_addr;
    var found: ?usize = null;
    for (items) |it| {
        if (it == .label and std.mem.eql(u8, it.label, name)) {
            if (found != null) @compileError("label duplicado: " ++ name);
            found = addr;
        }
        addr += it.size();
    }
    return found orelse @compileError("label nao encontrado: " ++ name);
}

pub fn assemble(comptime items: []const Item) [assembledSize(items)]u8 {
    return comptime blk: {
        @setEvalBranchQuota(100_000);
        const n = assembledSize(items);
        if (vm.program_load_addr + n > vm.Memory.total_memory_bytes) @compileError("programa grande demais");

        var out: [n]u8 = undefined;
        var pos: usize = 0;
        for (items) |it| {
            const word: ?u16 = switch (it) {
                .label => null,
                .op => |w| w,
                .addr => |a| a.op | labelAddr(items, a.target),
                .data => |d| {
                    @memcpy(out[pos..][0..d.len], d);
                    pos += d.len;
                    continue;
                },
            };
            if (word) |w| {
                out[pos] = @intCast(w >> 8);
                out[pos + 1] = @truncate(w);
                pos += 2;
            }
        }
        break :blk out;
    };
}

const V0: u4 = 0x0;
const V1: u4 = 0x1;
const V2: u4 = 0x2;
const V3: u4 = 0x3;
const V4: u4 = 0x4;
const V5: u4 = 0x5;
const V6: u4 = 0x6;
const V7: u4 = 0x7;
const V8: u4 = 0x8;
const V9: u4 = 0x9;
const VA: u4 = 0xA;
const VB: u4 = 0xB;
const VC: u4 = 0xC;
const VD: u4 = 0xD;
const VE: u4 = 0xE;
const VF: u4 = 0xF;

fn X(x: u4) u16 {
    return @as(u16, x) << 8;
}
fn Y(y: u4) u16 {
    return @as(u16, y) << 4;
}
fn op(w: u16) Item {
    return .{ .op = w };
}
fn label(name: []const u8) Item {
    return .{ .label = name };
}
fn data(bytes: []const u8) Item {
    return .{ .data = bytes };
}

const cls = op(0x00E0);
const ret = op(0x00EE);
fn jp(t: []const u8) Item {
    return .{ .addr = .{ .op = 0x1000, .target = t } };
}
fn call(t: []const u8) Item {
    return .{ .addr = .{ .op = 0x2000, .target = t } };
}
/// I = endereço do label
fn ldi(t: []const u8) Item {
    return .{ .addr = .{ .op = 0xA000, .target = t } };
}
/// pula a próxima se Vx == kk
fn se(x: u4, kk: u8) Item {
    return op(0x3000 | X(x) | kk);
}
/// pula a próxima se Vx != kk
fn sne(x: u4, kk: u8) Item {
    return op(0x4000 | X(x) | kk);
}
fn ld(x: u4, kk: u8) Item {
    return op(0x6000 | X(x) | kk);
}
/// Vx += kk (sem carry)
fn add(x: u4, kk: u8) Item {
    return op(0x7000 | X(x) | kk);
}
/// Vx = Vy
fn mov(x: u4, y: u4) Item {
    return op(0x8000 | X(x) | Y(y));
}
fn bor(x: u4, y: u4) Item {
    return op(0x8001 | X(x) | Y(y));
}
/// Vx += Vy, VF = carry
fn addv(x: u4, y: u4) Item {
    return op(0x8004 | X(x) | Y(y));
}
/// Vx -= Vy, VF = 1 se não houve borrow (Vx >= Vy)
fn sub(x: u4, y: u4) Item {
    return op(0x8005 | X(x) | Y(y));
}
/// Vx >>= 1, VF = lsb
fn shr(x: u4) Item {
    return op(0x8006 | X(x));
}
/// Vx <<= 1, VF = msb
fn shl(x: u4) Item {
    return op(0x800E | X(x));
}
fn drw(x: u4, y: u4, n: u4) Item {
    return op(0xD000 | X(x) | Y(y) | n);
}
/// pula a próxima se a tecla Vx está pressionada
fn skp(x: u4) Item {
    return op(0xE09E | X(x));
}
/// pula a próxima se a tecla Vx NÃO está pressionada
fn sknp(x: u4) Item {
    return op(0xE0A1 | X(x));
}
fn gdt(x: u4) Item {
    return op(0xF007 | X(x));
}
/// espera uma tecla e guarda em Vx
fn key(x: u4) Item {
    return op(0xF00A | X(x));
}
fn sdt(x: u4) Item {
    return op(0xF015 | X(x));
}
fn sst(x: u4) Item {
    return op(0xF018 | X(x));
}
/// I = sprite da fonte para o dígito Vx
fn font(x: u4) Item {
    return op(0xF029 | X(x));
}
/// BCD de Vx em I, I+1, I+2
fn bcd(x: u4) Item {
    return op(0xF033 | X(x));
}
/// V0..Vx = memória[I..]
fn load(x: u4) Item {
    return op(0xF065 | X(x));
}

const key_add: u8 = 0xA;
const key_eq: u8 = 0xB;
const key_sub: u8 = 0xC;
const key_mul: u8 = 0xD;
const key_div: u8 = 0xE;
const key_clear: u8 = 0xF;

// ---------------------------------------------------------------------------
// Rotinas compartilhadas
// ---------------------------------------------------------------------------

/// readnum: lê até 3 dígitos desenhando cada um em (V5, V6), avançando V5.
/// Retorna ao receber uma tecla que não é dígito.
///   saída: V8 = número, V4 = qtd. de dígitos, V0 = tecla final, VC = 1 se passou de 255
/// rn_resume continua a leitura sem zerar o número (V8, V4 e VC preservados).
/// Usa V0, V4, V5, V8, V9, VA, VC, VF.
const readnum = [_]Item{
    label("readnum"),
    ld(V8, 0),
    ld(V4, 0),
    ld(VC, 0),
    label("rn_resume"),
    key(V0),
    mov(V9, V0),
    ld(VA, 10),
    sub(V9, VA), // VF = 1 se V0 >= 10 (não é dígito)
    se(VF, 0),
    ret,
    sne(V4, 3),
    jp("rn_resume"), // já tem 3 dígitos: ignora
    font(V0),
    drw(V5, V6, 5),
    add(V5, 5),
    add(V4, 1),
    // V8 = V8 * 10 + V0, marcando overflow em VC
    mov(V9, V8),
    addv(V8, V8), // x2
    se(VF, 0),
    ld(VC, 1),
    addv(V8, V8), // x4
    se(VF, 0),
    ld(VC, 1),
    addv(V8, V9), // x5
    se(VF, 0),
    ld(VC, 1),
    addv(V8, V8), // x10
    se(VF, 0),
    ld(VC, 1),
    addv(V8, V0), // + dígito
    se(VF, 0),
    ld(VC, 1),
    jp("rn_resume"),
};

/// draw_mmss: limpa a tela e desenha V7:V8 (minutos:segundos) centralizado.
/// Usa V0, V1, V2, V5, V6, I.
const draw_mmss = [_]Item{
    label("draw_mmss"),
    cls,
    ld(V5, 20),
    ld(V6, 13),
    ldi("buf"),
    bcd(V7),
    load(V2),
    font(V1),
    drw(V5, V6, 5),
    add(V5, 5),
    font(V2),
    drw(V5, V6, 5),
    add(V5, 5),
    ldi("spr_colon"),
    drw(V5, V6, 5),
    add(V5, 4),
    ldi("buf"),
    bcd(V8),
    load(V2),
    font(V1),
    drw(V5, V6, 5),
    add(V5, 5),
    font(V2),
    drw(V5, V6, 5),
    ret,
};

/// wait_release: espera a tecla V0 ser solta.
const wait_release = [_]Item{
    label("wait_release"),
    skp(V0),
    ret,
    jp("wait_release"),
};

const sprites = [_]Item{
    label("buf"),         data(&.{ 0, 0, 0 }),
    label("spr_plus"),    data(&.{ 0x00, 0x40, 0xE0, 0x40, 0x00 }),
    label("spr_minus"),   data(&.{ 0x00, 0x00, 0xE0, 0x00, 0x00 }),
    label("spr_mul"),     data(&.{ 0x00, 0xA0, 0x40, 0xA0, 0x00 }),
    label("spr_div"),     data(&.{ 0x40, 0x00, 0xE0, 0x00, 0x40 }),
    label("spr_eq"),      data(&.{ 0x00, 0xE0, 0x00, 0xE0, 0x00 }),
    label("spr_colon"),   data(&.{ 0x00, 0x40, 0x00, 0x40, 0x00 }),
    label("spr_x"),       data(&.{ 0x00, 0x00, 0xA0, 0x40, 0xA0 }),
    label("spr_b"),       data(&.{ 0x80, 0x80, 0xE0, 0xA0, 0xE0 }),
};

// ---------------------------------------------------------------------------
// Calculadora
//   V1 = A, V2 = B, V3 = operação, V7 = resultado
//   VD = erro (overflow / divisão por zero), VE = resultado negativo
// ---------------------------------------------------------------------------

pub const calculator = assemble(&([_]Item{
    label("start"),
    cls,
    ld(V5, 2),
    ld(V6, 6),
    call("readnum"),
    // --- primeiro número + operador ---
    label("a_check"),
    sne(V0, key_clear),
    jp("start"),
    sne(V4, 0),
    jp("a_again"), // ainda sem dígitos
    sne(V0, key_add),
    jp("a_op"),
    sne(V0, key_sub),
    jp("a_op"),
    sne(V0, key_mul),
    jp("a_op"),
    sne(V0, key_div),
    jp("a_op"),
    label("a_again"),
    call("rn_resume"),
    jp("a_check"),
    label("a_op"),
    mov(V1, V8),
    mov(VD, VC),
    mov(V3, V0),
    ldi("spr_plus"),
    sne(V3, key_sub),
    ldi("spr_minus"),
    sne(V3, key_mul),
    ldi("spr_mul"),
    sne(V3, key_div),
    ldi("spr_div"),
    drw(V5, V6, 5),
    add(V5, 5),
    // --- segundo número + '=' ---
    call("readnum"),
    label("b_check"),
    sne(V0, key_clear),
    jp("start"),
    sne(V4, 0),
    jp("b_again"),
    sne(V0, key_eq),
    jp("b_eq"),
    label("b_again"),
    call("rn_resume"),
    jp("b_check"),
    label("b_eq"),
    mov(V2, V8),
    bor(VD, VC),
    ld(VE, 0),
    se(VD, 0),
    jp("show_err"),
    sne(V3, key_add),
    jp("do_add"),
    sne(V3, key_sub),
    jp("do_sub"),
    sne(V3, key_mul),
    jp("do_mul"),
    // --- divisão inteira por subtrações sucessivas ---
    sne(V2, 0),
    jp("show_err"),
    ld(V7, 0),
    label("div_loop"),
    mov(V9, V1),
    sub(V9, V2), // VF = 1 se V1 >= V2
    se(VF, 1),
    jp("show_res"),
    mov(V1, V9),
    add(V7, 1),
    jp("div_loop"),
    // --- soma ---
    label("do_add"),
    mov(V7, V1),
    addv(V7, V2),
    se(VF, 0),
    jp("show_err"),
    jp("show_res"),
    // --- subtração (com sinal) ---
    label("do_sub"),
    mov(V7, V1),
    sub(V7, V2),
    se(VF, 0),
    jp("show_res"),
    mov(V7, V2),
    sub(V7, V1),
    ld(VE, 1),
    jp("show_res"),
    // --- multiplicação por somas sucessivas ---
    label("do_mul"),
    ld(V7, 0),
    mov(V9, V2),
    label("mul_loop"),
    sne(V9, 0),
    jp("show_res"),
    addv(V7, V1),
    se(VF, 0),
    jp("show_err"),
    add(V9, 0xFF), // V9 -= 1
    jp("mul_loop"),
    // --- mostra "=R" ou "=-R" ---
    label("show_res"),
    call("draw_eq"),
    sne(VE, 0),
    jp("sr_num"),
    ldi("spr_minus"),
    drw(V5, V6, 5),
    add(V5, 5),
    label("sr_num"),
    ldi("buf"),
    bcd(V7),
    load(V2), // V0 centena, V1 dezena, V2 unidade
    ld(V9, 0),
    sne(V0, 0),
    jp("sr_tens"),
    font(V0),
    drw(V5, V6, 5),
    add(V5, 5),
    ld(V9, 1),
    label("sr_tens"),
    se(V1, 0),
    jp("sr_tens_draw"),
    se(V9, 1),
    jp("sr_ones"),
    label("sr_tens_draw"),
    font(V1),
    drw(V5, V6, 5),
    add(V5, 5),
    label("sr_ones"),
    font(V2),
    drw(V5, V6, 5),
    jp("done"),
    // --- mostra "=E" ---
    label("show_err"),
    call("draw_eq"),
    ld(V0, 0xE),
    font(V0),
    drw(V5, V6, 5),
    // --- qualquer tecla: nova conta ---
    label("done"),
    key(V0),
    jp("start"),
    label("draw_eq"),
    ld(V5, 2),
    ld(V6, 20),
    ldi("spr_eq"),
    drw(V5, V6, 5),
    add(V5, 5),
    ret,
} ++ readnum ++ sprites));

// ---------------------------------------------------------------------------
// Cronômetro: V7 = minutos, V8 = segundos
// ---------------------------------------------------------------------------

pub const stopwatch = assemble(&([_]Item{
    label("reset"),
    ld(V7, 0),
    ld(V8, 0),
    call("draw_mmss"),
    label("paused"),
    key(V0),
    sne(V0, key_clear),
    jp("reset"),
    se(V0, key_eq),
    jp("paused"),
    call("wait_release"),
    label("run"),
    ld(V0, 60),
    sdt(V0), // 1 segundo
    label("tick"),
    ld(V0, key_eq),
    sknp(V0),
    jp("pause"),
    ld(V0, key_clear),
    sknp(V0),
    jp("reset"),
    gdt(V0),
    se(V0, 0),
    jp("tick"),
    add(V8, 1),
    se(V8, 60),
    jp("redraw"),
    ld(V8, 0),
    add(V7, 1),
    ld(V0, 8),
    sst(V0), // apito a cada minuto
    se(V7, 100),
    jp("redraw"),
    ld(V7, 0),
    label("redraw"),
    call("draw_mmss"),
    jp("run"),
    label("pause"),
    call("wait_release"),
    jp("paused"),
} ++ draw_mmss ++ wait_release ++ sprites));

// ---------------------------------------------------------------------------
// Temporizador: lê segundos, converte para V7:V8 e conta até zero
// ---------------------------------------------------------------------------

pub const timer = assemble(&([_]Item{
    label("start"),
    cls,
    ld(V5, 2),
    ld(V6, 2),
    call("readnum"),
    label("t_check"),
    sne(V0, key_clear),
    jp("start"),
    sne(V4, 0),
    jp("t_again"),
    sne(V0, key_eq),
    jp("t_go"),
    label("t_again"),
    call("rn_resume"),
    jp("t_check"),
    label("t_go"),
    se(VC, 0),
    jp("start"), // passou de 255
    // V7 = V8 / 60, V8 = V8 % 60
    ld(V7, 0),
    ld(VA, 60),
    label("t_div"),
    mov(V9, V8),
    sub(V9, VA),
    se(VF, 1),
    jp("t_show"),
    mov(V8, V9),
    add(V7, 1),
    jp("t_div"),
    label("t_show"),
    call("draw_mmss"),
    label("t_loop"),
    mov(V0, V7),
    bor(V0, V8),
    sne(V0, 0),
    jp("t_done"),
    ld(V0, 60),
    sdt(V0),
    label("t_wait"),
    ld(V0, key_clear),
    sknp(V0),
    jp("start"),
    gdt(V0),
    se(V0, 0),
    jp("t_wait"),
    se(V8, 0),
    jp("t_dec"),
    ld(V8, 60),
    add(V7, 0xFF),
    label("t_dec"),
    add(V8, 0xFF),
    call("draw_mmss"),
    jp("t_loop"),
    label("t_done"),
    ld(V0, 45),
    sst(V0), // alarme
    key(V0),
    jp("start"),
} ++ readnum ++ draw_mmss ++ sprites));

// ---------------------------------------------------------------------------
// Conversor: decimal -> 0xHH e 0bBBBBBBBB
// ---------------------------------------------------------------------------

pub const converter = assemble(&([_]Item{
    label("start"),
    cls,
    ld(V5, 2),
    ld(V6, 2),
    call("readnum"),
    label("c_check"),
    sne(V0, key_clear),
    jp("start"),
    sne(V4, 0),
    jp("c_again"),
    sne(V0, key_eq),
    jp("c_go"),
    label("c_again"),
    call("rn_resume"),
    jp("c_check"),
    label("c_go"),
    ld(V5, 2),
    ld(V6, 11),
    ld(V0, 0),
    font(V0),
    drw(V5, V6, 5),
    add(V5, 5),
    se(VC, 0),
    jp("c_err"),
    // hexadecimal
    ldi("spr_x"),
    drw(V5, V6, 5),
    add(V5, 5),
    mov(V0, V8),
    shr(V0),
    shr(V0),
    shr(V0),
    shr(V0),
    font(V0),
    drw(V5, V6, 5),
    add(V5, 5),
    font(V8),
    drw(V5, V6, 5),
    // binário
    ld(V5, 2),
    ld(V6, 20),
    ld(V0, 0),
    font(V0),
    drw(V5, V6, 5),
    add(V5, 5),
    ldi("spr_b"),
    drw(V5, V6, 5),
    add(V5, 5),
    mov(V9, V8),
    ld(VA, 8),
    label("bin_loop"),
    shl(V9),
    mov(V0, VF), // bit mais significativo
    font(V0),
    drw(V5, V6, 5),
    add(V5, 5),
    add(VA, 0xFF),
    se(VA, 0),
    jp("bin_loop"),
    jp("c_done"),
    label("c_err"),
    ld(V0, 0xE),
    font(V0),
    drw(V5, V6, 5),
    label("c_done"),
    key(V0),
    jp("start"),
} ++ readnum ++ sprites));

// ---------------------------------------------------------------------------
// Testes (rodam os programas sem janela)
// ---------------------------------------------------------------------------

const Sim = struct {
    memory: vm.Memory,
    display: vm.Display,
    keypad: vm.Keypad,
    prng: std.Random.DefaultPrng,

    fn init(self: *Sim, rom: []const u8) !void {
        try self.memory.loadProgram(rom);
        self.display.clear();
        self.keypad.keys = @splat(false);
        self.prng = std.Random.DefaultPrng.init(0);
    }

    fn run(self: *Sim, steps: usize) !void {
        for (0..steps) |_| try self.memory.step(self.prng.random(), &self.memory, &self.display, &self.keypad);
    }

    /// aperta e solta uma tecla
    fn press(self: *Sim, k: u4) !void {
        self.keypad.keys[k] = true;
        try self.run(50);
        self.keypad.keys[k] = false;
        try self.run(2000);
    }

    fn typeKeys(self: *Sim, keys: []const u4) !void {
        for (keys) |k| try self.press(k);
    }
};

fn calc(keys: []const u4) !vm.Memory {
    var sim: Sim = undefined;
    try sim.init(&calculator);
    try sim.typeKeys(keys);
    return sim.memory;
}

test "calculadora: 123 + 45 = 168" {
    const m = try calc(&.{ 1, 2, 3, 0xA, 4, 5, 0xB });
    try std.testing.expectEqual(168, m.vars[V7]);
    try std.testing.expectEqual(0, m.vars[VD]);
}

test "calculadora: 12 - 100 = -88" {
    const m = try calc(&.{ 1, 2, 0xC, 1, 0, 0, 0xB });
    try std.testing.expectEqual(88, m.vars[V7]);
    try std.testing.expectEqual(1, m.vars[VE]);
}

test "calculadora: 15 * 17 = 255 e 16 * 16 = erro" {
    var m = try calc(&.{ 1, 5, 0xD, 1, 7, 0xB });
    try std.testing.expectEqual(255, m.vars[V7]);
    try std.testing.expectEqual(0, m.vars[VD]);
    m = try calc(&.{ 1, 6, 0xD, 1, 6, 0xB });
    try std.testing.expectEqual(0xE, m.vars[V0]); // mostrou "E"
}

test "calculadora: 200 / 7 = 28 e divisao por zero" {
    var m = try calc(&.{ 2, 0, 0, 0xE, 7, 0xB });
    try std.testing.expectEqual(28, m.vars[V7]);
    m = try calc(&.{ 9, 0xE, 0, 0xB });
    try std.testing.expectEqual(0xE, m.vars[V0]);
}

test "calculadora: numero acima de 255 da erro e quarto digito e ignorado" {
    var m = try calc(&.{ 3, 0, 0, 0xA, 1, 0xB });
    try std.testing.expectEqual(1, m.vars[VD]);
    m = try calc(&.{ 1, 2, 3, 4, 0xA, 1, 0xB });
    try std.testing.expectEqual(124, m.vars[V7]);
}

test "conversor: 200 -> 0xC8 / 0b11001000" {
    var sim: Sim = undefined;
    try sim.init(&converter);
    try sim.typeKeys(&.{ 2, 0, 0, 0xB });
    try std.testing.expectEqual(200, sim.memory.vars[V8]);
    try std.testing.expectEqual(0, sim.memory.vars[VA]); // terminou os 8 bits
}

test "temporizador: 75 segundos -> 01:15 e chega a zero" {
    var sim: Sim = undefined;
    try sim.init(&timer);
    try sim.typeKeys(&.{ 7, 5, 0xB });
    try std.testing.expectEqual(1, sim.memory.vars[V7]);
    try std.testing.expectEqual(15, sim.memory.vars[V8]);
    for (0..75 * 60 + 5) |_| {
        try sim.run(100);
        sim.memory.tickTimers();
    }
    try std.testing.expectEqual(0, sim.memory.vars[V7]);
    try std.testing.expectEqual(0, sim.memory.vars[V8]);
    try std.testing.expect(sim.memory.st > 0); // alarme tocando
}

test "cronometro: conta 2 segundos e pausa" {
    var sim: Sim = undefined;
    try sim.init(&stopwatch);
    try sim.run(100);
    try sim.press(0xB);
    for (0..125) |_| {
        try sim.run(100);
        sim.memory.tickTimers();
    }
    try sim.press(0xB);
    try std.testing.expectEqual(0, sim.memory.vars[V7]);
    try std.testing.expectEqual(2, sim.memory.vars[V8]);
}
