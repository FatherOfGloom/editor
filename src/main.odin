package main

import "core:container/bit_array"
import "core:fmt"
import "core:c"
import "core:strings"

import rl "vendor:raylib"

Buffer :: struct(T: typeid, N: u64) {
    items: [N]T,
    len: int,
}

buffer_append :: #force_inline proc(buffer: ^Buffer($T, $N), #no_broadcast value: T, loc := #caller_location) {
    assert(buffer.len < len(buffer.items), loc = loc)
    buffer.items[buffer.len] = value
    buffer.len += 1
}

buffer_append_many :: #force_inline proc(buffer: ^Buffer($T, $N), #no_broadcast values: ..T, loc := #caller_location) {
    assert(buffer.len + len(values) <= len(buffer.items), loc = loc)
    for val in values {
        buffer.items[buffer.len] = val
        buffer.len += 1
    }
}

buffer_reset :: #force_inline proc(buffer: ^Buffer($T, $N)) {
    buffer.len = 0
}

buffer_is_empty :: #force_inline proc(buffer: ^Buffer($T, $N)) -> bool {
    return buffer.len == 0
}

buffer_as_slice :: #force_inline proc(buffer: ^Buffer($T, $N)) -> []T {
    return buffer.items[:buffer.len]
}

static_append :: proc { buffer_append, buffer_append_many }
is_empty :: proc { buffer_is_empty }
reset :: proc { buffer_reset }
as_slice :: proc { buffer_as_slice }

MAX_UNICODE :: 0x10FFFF
FONT_SIZE_DEFAULT :: 32
BG_COLOR_DEFAULT :: rl.Color { 20, 20, 20, 255 }
FONT_FILE_PATH_DEFAULT :: "res/NotoSansTC-Regular.ttf"

Editor :: struct {
    char_queue: Buffer(u8, 16),
    loaded_codepoint_bits: bit_array.Bit_Array,
    loaded_codepoints: [dynamic]rune,
    file_contents: strings.Builder,
    need_update_font: bool,
    visible_text: string,
    font: rl.Font,
    font_file_path: cstring,
    font_size: i32,
    bg_color: rl.Color,
}

process_pressed_codepoint :: proc(e: ^Editor, codepoint: rune) {
    if codepoint < 0 || codepoint > MAX_UNICODE do return
    if bit_array.get(&e.loaded_codepoint_bits, int(codepoint)) do return

    bit_array.set(&e.loaded_codepoint_bits, int(codepoint))
    append(&e.loaded_codepoints, codepoint)
    e.need_update_font = true
}

enqueue_chars :: proc(e: ^Editor) {
    buffer_reset(&e.char_queue)

    for {
        u32_codepoint := rl.GetCharPressed();

        if u32_codepoint <= 0 { break }

        process_pressed_codepoint(e, u32_codepoint)

        fmt.printfln("pressed codepoint '%d'", u32_codepoint)

        utf8_size: c.int = 0
        utf8_codepoint := rl.CodepointToUTF8(u32_codepoint, &utf8_size)

        fmt.printfln("input cstr: '%s'", utf8_codepoint)

        static_append(&e.char_queue, ..(([^]u8)(utf8_codepoint))[:utf8_size])
    }
}

process_input :: proc(e: ^Editor) {
    enqueue_chars(e)

    if !is_empty(&e.char_queue) {
        strings.write_bytes(&e.file_contents, as_slice(&e.char_queue))
        e.visible_text = strings.to_string(e.file_contents)
    }

    if e.need_update_font {
        editor_update_font(e)
        e.need_update_font = false
    }
}

render :: proc(e: ^Editor) {
    rl.BeginDrawing()
    rl.ClearBackground(e.bg_color)
    // TODO: eliminate cloning
    rl.DrawTextEx(e.font, strings.clone_to_cstring(e.visible_text, context.temp_allocator), rl.Vector2{0, 0}, f32(e.font_size), 0, rl.WHITE)
    rl.EndDrawing()
} 

init :: proc(e: ^Editor) {
    bit_array.init(&e.loaded_codepoint_bits, MAX_UNICODE + 1)
    e.loaded_codepoints = make([dynamic]rune)

    for codepoint in 32..=126 {
        bit_array.set(&e.loaded_codepoint_bits, int(codepoint))
        append(&e.loaded_codepoints, rune(codepoint))
    }

    e.font_file_path = FONT_FILE_PATH_DEFAULT
    e.font_size = FONT_SIZE_DEFAULT
    editor_update_font(e)
    e.bg_color = BG_COLOR_DEFAULT
    // TODO: load input file
    strings.builder_init(&e.file_contents)
}

editor_update_font :: proc(e: ^Editor) {
    if e.font.texture.id != 0 {
        rl.UnloadFont(e.font)
    }

    e.font = rl.LoadFontEx(
        e.font_file_path, 
        e.font_size,
        ([^]rune)(raw_data(e.loaded_codepoints)), 
        i32(len(e.loaded_codepoints))
    )
}

main :: proc() {
    e := Editor {}
    fmt.println("Ur mom")

    rl.SetConfigFlags(rl.ConfigFlags {.WINDOW_RESIZABLE, .WINDOW_UNDECORATED})
    rl.InitWindow(800, 600, "Malware")
    rl.SetTargetFPS(60)
    defer rl.CloseWindow()

    init(&e)

    for !rl.WindowShouldClose() {
        process_input(&e)
        render(&e)
    }
}