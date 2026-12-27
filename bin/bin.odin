// Package bin reads little-endian numbers and fixed text out of map files.
package bin

import "core:encoding/endian"
import "core:math"
import "core:strings"

finite :: proc(v: f64) -> bool {
	return !math.is_nan(v) && !math.is_inf(v)
}

// text_at is the text up to its zero, or all of it.
text_at :: proc(bytes: []u8) -> string {
	end := strings.index_byte(string(bytes), 0)
	return string(end < 0 ? bytes : bytes[:end])
}

u16_at :: proc(data: []u8, o: int) -> u16 {
	v, _ := endian.get_u16(data[o:], .Little)
	return v
}

i16_at :: proc(data: []u8, o: int) -> i16 {
	return i16(u16_at(data, o))
}

u32_at :: proc(data: []u8, o: int) -> u32 {
	v, _ := endian.get_u32(data[o:], .Little)
	return v
}

i32_at :: proc(data: []u8, o: int) -> i32 {
	return i32(u32_at(data, o))
}

int_at :: proc(data: []u8, o: int) -> int {
	return int(i32_at(data, o))
}

f32_at :: proc(data: []u8, o: int) -> f32 {
	return transmute(f32)u32_at(data, o)
}

vec3_at :: proc(data: []u8, o: int) -> [3]f64 {
	return {f64(f32_at(data, o)), f64(f32_at(data, o + 4)), f64(f32_at(data, o + 8))}
}

// span says whether `amount` records from `first` fit in a table of `total`.
span :: proc(first, amount, total: int) -> bool {
	return first >= 0 && amount >= 0 && first + amount <= total
}
