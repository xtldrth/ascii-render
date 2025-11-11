package ascii_render

import "core:bufio"
import "core:flags"
import "core:fmt"
import "core:io"
import "core:math"
import "core:os"
import "core:strings"
import rl "vendor:raylib"
import img "vendor:stb/image"


ASCII_PIXELS :: " .:+*#%@"
THRESHOLD :: 100

EdgeData :: struct {
	magnitude: f32,
	angle:     f32,
}

is_edge :: proc(pixels: [^]u8, w, h, x, y: i32) -> (u8, bool) {
	return 0, true
}

sobel_edge_data_buf :: proc(gray, dst: [^]u8, edge_data_buf: []EdgeData, w, h: i32) {
	gx := [3][3]i32{{-1, 0, 1}, {-2, 0, 2}, {-1, 0, 1}}
	gy := [3][3]i32{{-1, -2, -1}, {0, 0, 0}, {1, 2, 1}}
	for y in 1 ..< h - 1 {
		for x in 1 ..< w - 1 {
			sum_x, sum_y: i32 = 0, 0

			for ky in i32(-1) ..= 1 {
				for kx in i32(-1) ..= 1 {
					pixel := gray[(y + ky) * w + (x + kx)]
					sum_x += i32(pixel) * gx[ky + 1][kx + 1]
					sum_y += i32(pixel) * gy[ky + 1][kx + 1]
				}
			}

			idx := y * w + x
			magnitude := math.sqrt(f32(sum_x * sum_x + sum_y * sum_y))
			dst[idx] = int(magnitude) > 255 ? 255 : u8(magnitude)
			edge_data_buf[idx].magnitude = magnitude
			edge_data_buf[idx].angle = math.atan2(f32(sum_y), f32(sum_x))
		}
	}
}

sobel_edge_data :: proc(gray: [^]u8, w, h: i32) -> ([^]u8, []EdgeData) {
	dst := ([^]u8)(os.heap_alloc(int(w * h)))
	result := [dynamic]EdgeData{}
	resize(&result, w * h)
	sobel_edge_data_buf(gray, dst, result[:], w, h)
	return dst, result[:]
}

edge_to_ascii :: proc(edge: EdgeData, threshold: f32) -> (u8, bool) {
	if edge.magnitude <= threshold {
		return 0, false
	}
	degrees := edge.angle * 180 / math.PI
	if degrees < 0 {
		degrees += 180
	}
	if degrees < 22.5 || degrees >= 157.5 {
		return '-', true
	} else if degrees >= 22.5 && degrees < 67.5 {
		return '/', true
	} else if degrees >= 67.5 && degrees < 112.5 {
		return '|', true
	} else {
		return '\\', true
	}
}

prepare_ascii_renderer_buf :: proc(buf: []u8, pixels: [^]u8, edge_data: []EdgeData, w, h: i32) {
	pixels_set := ASCII_PIXELS
	idx := 0
	for y in 0 ..< h {
		for x in 0 ..< w {
			pixel_idx := y * w + x
			if c, ok := edge_to_ascii(edge_data[pixel_idx], THRESHOLD); ok {
				buf[idx] = c
				idx += 1
				continue
			}
			gray := pixels[pixel_idx]
			buf[idx] = pixels_set[(i32(gray) * (len(ASCII_PIXELS) - 1)) / 255]
			idx += 1
		}
		buf[idx] = '\n'
		idx += 1
	}
	buf[w * h] = 0
}

nearest_neighbor_interpolation_with_buf :: proc(
	src, dst: [^]u8,
	old_w, old_h, new_w, new_h, c: i32,
) {
	x_scale_factor := f32(old_w) / f32(new_w)
	y_scale_factor := f32(old_h) / f32(new_h)
	for y in 0 ..< new_h {
		for x in 0 ..< new_w {
			src_x := i32(f32(x) * x_scale_factor)
			src_y := i32(f32(y) * y_scale_factor)

			dst_idx := (y * new_w + x) * c
			src_idx := (src_y * old_w + src_x) * c

			dst[dst_idx + 0] = src[src_idx + 0]
			dst[dst_idx + 1] = src[src_idx + 1]
			dst[dst_idx + 2] = src[src_idx + 2]
		}
	}
}


nearest_neighbor_interpolation :: proc(src: [^]u8, old_w, old_h, new_w, new_h, c: i32) -> [^]u8 {
	dst := ([^]u8)(os.heap_alloc(int(new_w * new_h * c)))
	nearest_neighbor_interpolation_with_buf(src, dst, old_w, old_h, new_w, new_h, c)
	return dst
}

to_grayscale :: proc(src: [^]u8, w, h, c: i32) -> [^]u8 {
	gray := ([^]u8)(os.heap_alloc(int(w * h)))
	to_grayscale_with_buf(src, gray, w, h, c)
	return gray
}

to_grayscale_with_buf :: proc(src, dst: [^]u8, w, h, c: i32) {
	for y in 0 ..< h {
		for x in 0 ..< w {
			i := (y * w + x) * c
			r := src[i + 0]
			g := src[i + 1]
			b := src[i + 2]
			dst[y * w + x] = (u8)(0.299 * f32(r) + 0.587 * f32(g) + 0.114 * f32(b))
		}
	}
}

Options :: struct {
	img_path: string `usage:"image path"`,
	gif_path: string `usage:"gif path"`,
}

Image :: struct {
	pixels:  [^]u8,
	w, h, c: i32,
}

process_image :: proc(path: string) -> (Image, []EdgeData) {
	w, h, c: i32
	img_path := strings.unsafe_string_to_cstring(path)
	src_img_bytes := img.load(img_path, &w, &h, &c, 3)

	fmt.printfln("original img sizes: w = %d, h = %d, c = %d", w, h, c)

	new_w, new_h: i32
	base := i32(220)
	if w > h {
		new_w, new_h = i32(base), i32((f32(base) * f32(h) / f32(w)))
	} else {
		new_w, new_h = i32(f32(base) * f32(w) / f32(h)), i32(base)
	}
	img_bytes := nearest_neighbor_interpolation(src_img_bytes, w, h, new_w, new_h, c)
	img.image_free(src_img_bytes)
	gray := to_grayscale(img_bytes, new_w, new_h, c)
	c = 1
	os.heap_free(img_bytes)

	fmt.printfln("downscaled img sizes: w = %d, h = %d", new_w, new_h)

	buf := strings.Builder{}
	strings.builder_init(&buf)
	resized_path := fmt.sbprintf(&buf, "downscaled-%s", img_path)
	img.write_png(
		strings.unsafe_string_to_cstring(resized_path),
		new_w,
		new_h,
		c,
		rawptr(gray),
		new_w,
	)
	sobel, edge_data := sobel_edge_data(gray, new_w, new_h)
	strings.builder_destroy(&buf)
	sobel_path := fmt.sbprintf(&buf, "sobel-%s", img_path)
	img.write_png(
		strings.unsafe_string_to_cstring(sobel_path),
		new_w,
		new_h,
		c,
		rawptr(sobel),
		new_w,
	)
	os.heap_free(sobel)
	return Image{pixels = gray, w = new_w, h = new_h, c = c}, edge_data
}

render_image :: proc(img_path: string) {
	image, edge_data := process_image(img_path)

	rl.SetConfigFlags({.WINDOW_RESIZABLE})
	rl.InitWindow(INIT_WIDTH, INIT_HEIGH, "ASCII renderer")
	rl.SetTargetFPS(60)
	font := rl.LoadFont("recources/square.ttf")
	buf := make([dynamic]u8, image.w * image.h + image.h)
	prepare_ascii_renderer_buf(buf[:], image.pixels, edge_data, image.w, image.h)
	builder := strings.Builder {
		buf = buf,
	}
	for !rl.WindowShouldClose() {
		win_w, win_h := rl.GetRenderWidth(), rl.GetRenderHeight()
		text := strings.to_cstring(&builder)
		text_width := rl.MeasureTextEx(font, text, FONT_SIZE, LETTER_SPACING)
		rl.BeginDrawing()
		rl.ClearBackground(rl.BLACK)
		{
			rl.DrawTextEx(
				font,
				text,
				rl.Vector2{(f32(win_w) - f32(text_width.x)) / 2, (f32(win_h) - text_width.y) / 2},
				FONT_SIZE,
				LETTER_SPACING,
				rl.Color{0xfe, 0xc8, 0x9a, 255},
			)
		}
		rl.EndDrawing()
	}
}

INIT_WIDTH :: 1920
INIT_HEIGH :: 1080

FONT_SIZE :: 4
LETTER_SPACING :: 1

Gif :: struct {
	data:            [^]u8,
	delays:          [^]i32,
	w, h, c, frames: i32,
}

get_gif_data :: proc(path: string) -> Gif {
	data, ok := os.read_entire_file(path)
	if !ok {
		fmt.eprint("failed to read file size")
		os.exit(1)
	}
	delays: [^]i32
	w, h, frames, c: i32
	gif_data := img.load_gif_from_memory(
		raw_data(data),
		i32(len(data)),
		&delays,
		&w,
		&h,
		&frames,
		&c,
		3,
	)
	return Gif{data = gif_data, delays = delays, w = w, h = h, c = 3, frames = frames}
}

get_gif_frame_buf :: proc(gif: Gif, frame_idx: i32) -> [^]u8 {
	frame_size := gif.w * gif.h * gif.c
	return ([^]u8)(uintptr(gif.data) + uintptr(frame_size * frame_idx))
}

resize_gif :: proc(gif: Gif, new_w, new_h, c: i32) -> Gif {
	dst := ([^]u8)(os.heap_alloc(int(new_w * new_h * c * gif.frames)))
	old_frame_size := gif.w * gif.h * gif.c
	new_frame_size := new_w * new_h * gif.c
	new_gif := Gif {
		data   = dst,
		w      = new_w,
		h      = new_h,
		c      = c,
		delays = gif.delays,
		frames = gif.frames,
	}
	for frame in 0 ..< gif.frames {
		src_frame_ptr := get_gif_frame_buf(gif, frame)
		dst_frame_ptr := get_gif_frame_buf(new_gif, frame)

		nearest_neighbor_interpolation_with_buf(
			src_frame_ptr,
			dst_frame_ptr,
			gif.w,
			gif.h,
			new_w,
			new_h,
			c,
		)
	}
	return new_gif
}

gif_to_grayscale :: proc(gif: Gif, dst: [^]u8) {
	dst_gif := gif
	dst_gif.data = dst
	dst_gif.c = 1
	for frame in 0 ..< gif.frames {
		src_buf := get_gif_frame_buf(gif, frame)
		dst_buf := get_gif_frame_buf(dst_gif, frame)
		to_grayscale_with_buf(src_buf, dst_buf, gif.w, gif.h, gif.c)
	}
}

gif_sobel :: proc(gif: Gif, dst: [^]u8, frames_edge_data: [][]EdgeData) {
	dst_gif := gif
	dst_gif.data = dst
	for frame in 0 ..< gif.frames {
		src_ptr := get_gif_frame_buf(gif, frame)
		dst_ptr := get_gif_frame_buf(dst_gif, frame)
		sobel_edge_data_buf(src_ptr, dst_ptr, frames_edge_data[frame], gif.w, gif.h)
	}
}


render_gif :: proc(path: string) {
	rl.SetConfigFlags({.WINDOW_RESIZABLE})
	rl.InitWindow(INIT_WIDTH, INIT_HEIGH, "ASCII renderer")
	rl.SetTargetFPS(60)
	font := rl.LoadFont("recources/square.ttf")
	src_gif := get_gif_data(path)

	new_w, new_h: i32
	base := i32(220)
	if src_gif.w > src_gif.h {
		new_w, new_h = i32(base), i32((f32(base) * f32(src_gif.h) / f32(src_gif.w)))
	} else {
		new_w, new_h = i32(f32(base) * f32(src_gif.w) / f32(src_gif.h)), i32(base)
	}
	resized_gif := resize_gif(src_gif, new_w, new_h, src_gif.c)
	gray_gif_buf := ([^]u8)(os.heap_alloc(int(resized_gif.w * resized_gif.h * resized_gif.frames)))
	gif_to_grayscale(resized_gif, gray_gif_buf)
	gray_gif := resized_gif
	gray_gif.data = gray_gif_buf
	gray_gif.c = 1

	frames_edge_data := make([dynamic][]EdgeData, gray_gif.frames)
	for frame in 0 ..< gray_gif.frames {
		frames_edge_data[frame] = make([dynamic]EdgeData, gray_gif.w * gray_gif.h)[:]
	}
	sobel_gif_buf := ([^]u8)(
		os.heap_alloc(int(resized_gif.w * resized_gif.h * resized_gif.frames)),
	)
	gif_sobel(gray_gif, sobel_gif_buf, frames_edge_data[:])
	gif := gray_gif
	gif.data = sobel_gif_buf


	ascii_frame_buf := make([dynamic]u8, resized_gif.w * resized_gif.h + resized_gif.h)
	prepare_ascii_renderer_buf(
		ascii_frame_buf[:],
		get_gif_frame_buf(gif, 0),
		frames_edge_data[0],
		gif.w,
		gif.h,
	)
	text := cstring(raw_data(ascii_frame_buf))

	frame := i32(0)
	time_accumulator: f64 = 0
	paused := false
	for !rl.WindowShouldClose() {
		win_w, win_h := rl.GetRenderWidth(), rl.GetRenderHeight()
		dt := f64(rl.GetFrameTime())
		if rl.GetKeyPressed() == .SPACE {
			paused = !paused
		}
		frame_delay := f64(gif.delays[frame]) / 1000.0
		if time_accumulator >= frame_delay {
			time_accumulator -= frame_delay
			frame = (frame + 1) % gif.frames
			prepare_ascii_renderer_buf(
				ascii_frame_buf[:],
				get_gif_frame_buf(gif, frame),
				frames_edge_data[frame],
				gif.w,
				gif.h,
			)
			text = cstring(raw_data(ascii_frame_buf))
		}
		if !paused {
			time_accumulator += dt
		}

		frame_buf := get_gif_frame_buf(gif, frame)
		text_width := rl.MeasureTextEx(font, text, FONT_SIZE, LETTER_SPACING)

		rl.BeginDrawing()
		rl.ClearBackground(rl.BLACK)
		{
			rl.DrawTextEx(
				font,
				text,
				rl.Vector2{(f32(win_w) - f32(text_width.x)) / 2, (f32(win_h) - text_width.y) / 2},
				// rl.Vector2{0, 0},
				FONT_SIZE,
				LETTER_SPACING,
				rl.Color{0xfe, 0xc8, 0x9a, 255},
			)
			for y in 0 ..< gif.h {
				for x in 0 ..< gif.w {
					pixel_idx := (y * gif.w + x) * gif.c
					color := rl.Color {
						0 = frame_buf[pixel_idx],
						1 = frame_buf[pixel_idx],
						2 = frame_buf[pixel_idx],
						3 = 255,
					}
					rl.DrawPixel(x, y, color)
				}
			}
			frame_buf = get_gif_frame_buf(resized_gif, frame)
			for y in 0 ..< resized_gif.h {
				for x in 0 ..< resized_gif.w {
					pixel_idx := (y * resized_gif.w + x) * resized_gif.c
					color := rl.Color {
						0 = frame_buf[pixel_idx + 0],
						1 = frame_buf[pixel_idx + 1],
						2 = frame_buf[pixel_idx + 2],
						3 = 255,
					}
					rl.DrawPixel(x + gif.w + 10, y, color)
				}
			}
			debug_font_size :: 20
			debug_text := fmt.ctprintf(
				"Frame: %d/%d | Delay: %dms",
				frame + 1,
				gif.frames,
				gif.delays[frame] * 10,
			)
			debug_text_width := rl.MeasureText(debug_text, debug_font_size)
			rl.DrawText(
				debug_text,
				rl.GetRenderWidth() - debug_text_width - 10,
				rl.GetRenderHeight() - FONT_SIZE - 10,
				debug_font_size,
				rl.GREEN,
			)
		}
		rl.EndDrawing()
	}
}

main :: proc() {
	opt: Options
	flags.parse_or_exit(&opt, os.args, .Unix)
	if len(opt.img_path) > 0 {
		render_image(opt.img_path)
	} else if len(opt.gif_path) > 0 {
		render_gif(opt.gif_path)
	} else {
		w := bufio.Writer{}
		iow := io.Writer{}
		bufio.writer_init(&w, iow)
		iowriter := bufio.writer_to_writer(&w)
		flags.write_usage(iowriter, Options, os.args[0])
		os.write(os.stdout, w.buf)
	}
}
