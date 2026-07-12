package main

import "core:unicode/utf8"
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
    for value in values {
        buffer.items[buffer.len] = value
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
X_SPACING_DEFAULT :: 0.0
Y_SPACING_DEFAULT :: 2.0

Editor :: struct {
    input_utf8: Buffer(u8, 16),
    loaded_codepoint_bits: bit_array.Bit_Array,
    loaded_codepoints: [dynamic]rune,
    file_contents: strings.Builder,
    cursor: u64,
    need_update_font: bool,
    visible_text: string,
    font: rl.Font,
    font_file_path: cstring,
    font_size: i32,
    bg_color: rl.Color,
    line_count: int,
    x_spacing: f32,
    y_spacing: f32,
}

editor_insert_utf8_bytes :: proc(e: ^Editor, utf8_bytes: []u8) {
    if len(utf8_bytes) == 0 do return
    old_len := len(e.file_contents.buf)
    new_len := old_len + len(utf8_bytes)

    resize(&e.file_contents.buf, new_len)

    copy(e.file_contents.buf[int(e.cursor) + len(utf8_bytes):], e.file_contents.buf[e.cursor:old_len])
    copy(e.file_contents.buf[e.cursor:int(e.cursor) + len(utf8_bytes)], utf8_bytes)

    e.visible_text = strings.to_string(e.file_contents)
    e.cursor += u64(len(utf8_bytes))
}

editor_insert_rune :: proc(e: ^Editor, r: rune) {
    buf, n := utf8.encode_rune(r)
    editor_insert_utf8_bytes(e, buf[:n])
}

editor_insert_string :: proc(e: ^Editor, s: string) {
    editor_insert_utf8_bytes(e, transmute([]u8)s)
}

insert :: proc { 
    editor_insert_utf8_bytes, 
    editor_insert_rune,
    editor_insert_string,
}

editor_backspace :: proc(e: ^Editor) {
    if len(e.file_contents.buf) == 0 do return
    if e.cursor == 0 do return
    r, w := utf8.decode_last_rune(e.file_contents.buf[:e.cursor])
    if w == 0 || e.cursor < u64(w) do return
    copy(e.file_contents.buf[int(e.cursor) - w:], e.file_contents.buf[e.cursor:])
    resize(&e.file_contents.buf, len(e.file_contents.buf) - w)
    if r == '\n' do e.line_count -= 1
    e.visible_text = strings.to_string(e.file_contents)
    e.cursor -= u64(w)
}

editor_process_codepoint :: proc(e: ^Editor, codepoint: rune) {
    if codepoint < 0 || codepoint > MAX_UNICODE do return
    if bit_array.get(&e.loaded_codepoint_bits, int(codepoint)) do return
    bit_array.set(&e.loaded_codepoint_bits, int(codepoint))
    append(&e.loaded_codepoints, codepoint)
    e.need_update_font = true
}

KEY_REPEAT_DELAY : f32 : 0.5
KEY_REPEAT_INTERVAL : f32 : 0.02

input_key_default :: proc "contextless" (key: rl.KeyboardKey, repeat_delay: f32 = KEY_REPEAT_DELAY, repeat_interval: f32 = KEY_REPEAT_INTERVAL) -> InputKey {
    return InputKey { key = key, repeat_delay = repeat_delay, repeat_interval = repeat_interval }
}

input_key :: proc { input_key_default }

BACKSPACE : InputKey = input_key(rl.KeyboardKey.BACKSPACE)
ENTER : InputKey = input_key(rl.KeyboardKey.ENTER)
ARROW_LEFT : InputKey = input_key(rl.KeyboardKey.LEFT)
ARROW_RIGHT : InputKey = input_key(rl.KeyboardKey.RIGHT)

InputKey :: struct {
    key: rl.KeyboardKey,
    timer: f32,
    pressed: bool,
    repeat_delay: f32,
    repeat_interval: f32,
}

is_key_pressed_delayed :: proc(k: ^InputKey) -> bool {
    if rl.IsKeyPressed(k.key) {
        k.timer = 0.0
        k.pressed = false
        return true
    }

    if rl.IsKeyDown(k.key) {
        k.timer += rl.GetFrameTime()
        delay := k.pressed ? k.repeat_interval : k.repeat_delay
        if k.timer > delay {
            k.timer = 0.0
            k.pressed = true
            return true
        }
    } else {
        k.timer = 0.0
        k.pressed = false
    }

    return false
}

editor_move_cursor_left :: proc(e: ^Editor) {
    if e.cursor == 0 do return
    r, w := utf8.decode_last_rune_in_string(e.visible_text[:e.cursor])
    if r == '\n' do e.line_count -= 1
    e.cursor -= u64(w)
}

editor_move_cursor_right :: proc(e: ^Editor) {
    if e.cursor >= u64(len(e.visible_text)) do return
    r, w := utf8.decode_rune_in_string(e.visible_text[e.cursor:])
    if r == '\n' do e.line_count += 1
    e.cursor += u64(w)
}

editor_dequeue_pressed_chars :: proc(e: ^Editor) {
    reset(&e.input_utf8)

    for {
        u32_codepoint := rl.GetCharPressed();

        if u32_codepoint <= 0 { break }

        editor_process_codepoint(e, u32_codepoint)

        utf8_size: c.int = 0
        utf8_codepoint := rl.CodepointToUTF8(u32_codepoint, &utf8_size)

        fmt.printfln("input_utf8: '%s' codepoint: '%d' rune: '%c'", utf8_codepoint, u32_codepoint, u32_codepoint)

        static_append(&e.input_utf8, ..(([^]u8)(utf8_codepoint))[:utf8_size])
    }

    if !is_empty(&e.input_utf8) {
        insert(e, as_slice(&e.input_utf8))
    }

    if is_key_pressed_delayed(&BACKSPACE) {
        editor_backspace(e)
    }

    if is_key_pressed_delayed(&ENTER) {
        insert(e, '\n')
        e.line_count += 1
    }
    
    if rl.IsKeyPressed(rl.KeyboardKey.TAB) {
        insert(e, "    ")
    }

    if rl.IsKeyPressed(rl.KeyboardKey.V) && rl.IsKeyDown(rl.KeyboardKey.LEFT_CONTROL) {
        clipboard := string(rl.GetClipboardText())

        for r in clipboard {
            editor_process_codepoint(e, r)
            if r == '\n' do e.line_count += 1
        }

        fmt.printfln("inserting clipboard '%s'", clipboard)
        insert(e, clipboard)
    }

    if is_key_pressed_delayed(&ARROW_LEFT) {
        editor_move_cursor_left(e)
    }

    if is_key_pressed_delayed(&ARROW_RIGHT) {
        editor_move_cursor_right(e)
    }
}

editor_process_input :: #force_inline proc(e: ^Editor) {
    editor_dequeue_pressed_chars(e)

    if e.need_update_font {
        editor_reload_font(e)
        e.need_update_font = false
    }
}

measure_text_ex :: proc(font: rl.Font, text: string, fontSize: f32, x_spacing: f32, y_spacing: f32) -> [2]f32 {
    textSize := [2]f32{0, 0}

    if font.texture.id == 0 do return textSize

    tempByteCounter := 0
    byteCounter := 0
    textWidth: f32 = 0.0
    tempTextWidth: f32 = 0.0

    textHeight := fontSize;
    scaleFactor := fontSize/f32(font.baseSize)

    letter: rune = 0
    index: i32 = 0

    text_bytes := raw_data(text)

    for i : i32 = 0; i < i32(len(text)); {
        byteCounter += 1

        codepointByteCount: i32 = 0
        letter = rl.GetCodepointNext(cstring(&text_bytes[i]), &codepointByteCount)
        index = rl.GetGlyphIndex(font, letter)

        i += codepointByteCount

        if (letter != '\n') {
            if font.glyphs[index].advanceX > 0 { textWidth += cast(f32)font.glyphs[index].advanceX }
            else { textWidth += (font.recs[index].width + cast(f32)font.glyphs[index].offsetX) }
        } else {
            if tempTextWidth < textWidth { tempTextWidth = textWidth }
            byteCounter = 0
            textWidth = 0

            textHeight += (fontSize + y_spacing)
        }

        if tempByteCounter < byteCounter { tempByteCounter = byteCounter }
    }

    if tempTextWidth < textWidth { tempTextWidth = textWidth }

    textSize.x = tempTextWidth*scaleFactor + (f32)(tempByteCounter - 1)*x_spacing;
    textSize.y = textHeight;

    return textSize;
}

editor_render_cursor :: #force_inline proc(e: ^Editor) {
    // TODO: track nearest newline positions in editor_process_input to avoid scanning every frame
    prev_nl := strings.last_index(e.visible_text[:e.cursor], "\n")

    if prev_nl == -1 {
        prev_nl = 0
    }

    cursor_pos := measure_text_ex(e.font, string(e.visible_text[prev_nl:e.cursor]), f32(e.font_size), e.x_spacing, e.y_spacing)
    cursor_pos.y = f32(e.line_count) * (f32(e.font_size) + e.y_spacing)
    rl.DrawLine(i32(cursor_pos.x) + 2, i32(cursor_pos.y), i32(cursor_pos.x) + 2, i32(cursor_pos.y + cast(f32)e.font_size), rl.WHITE)
}

editor_render :: #force_inline proc(e: ^Editor) {
    rl.BeginDrawing()
    rl.ClearBackground(e.bg_color)
    // TODO: eliminate cloning and rewrite DrawTextEx to stop depending on '\0' terminator
    rl.DrawTextEx(e.font, strings.clone_to_cstring(e.visible_text, context.temp_allocator), rl.Vector2{0, 0}, f32(e.font_size), 0, rl.WHITE)
    editor_render_cursor(e)
    rl.EndDrawing()
} 

editor_init :: proc(e: ^Editor) {
    bit_array.init(&e.loaded_codepoint_bits, MAX_UNICODE + 1)
    e.loaded_codepoints = make([dynamic]rune)

    for codepoint in 32..=126 {
        bit_array.set(&e.loaded_codepoint_bits, int(codepoint))
        append(&e.loaded_codepoints, rune(codepoint))
    }

    // TODO: load input file
    strings.builder_init(&e.file_contents)

    e.bg_color = BG_COLOR_DEFAULT
    e.font_file_path = FONT_FILE_PATH_DEFAULT
    e.font_size = FONT_SIZE_DEFAULT
    e.x_spacing = X_SPACING_DEFAULT
    e.y_spacing = Y_SPACING_DEFAULT
    editor_reload_font(e)
}

editor_reload_font :: proc(e: ^Editor) {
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

    rl.SetConfigFlags(rl.ConfigFlags {.WINDOW_RESIZABLE, .WINDOW_TRANSPARENT})
    rl.InitWindow(800, 600, "Malware")
    rl.SetTargetFPS(60)
    defer rl.CloseWindow()

    editor_init(&e)

    for !rl.WindowShouldClose() {
        free_all(context.temp_allocator)
        editor_process_input(&e)
        editor_render(&e)
    }
}