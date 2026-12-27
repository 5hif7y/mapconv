// Package quake reads and writes the text .map files of the Quake family: the classic
// form (Quake 3 and its relatives, Call of Duty collision maps), Valve 220 (GoldSrc),
// brush primitives, and the id Tech 4 form. docs/formats/quake-map.md is the reference.
package quake

import "core:strconv"

Lexer :: struct {
	src:    string,
	pos:    int,
	line:   int,
	// text of the last token; quoted tells "(" from (.
	text:   string,
	quoted: bool,
	eof:    bool,
}

// next advances to the next token. Braces, brackets and parentheses are tokens of their
// own unless `word` is set: a texture name runs to the next blank, because GoldSrc names
// start with { for transparent textures.
next :: proc(l: ^Lexer, word := false) -> bool {
	for {
		for l.pos < len(l.src) && l.src[l.pos] <= ' ' && l.src[l.pos] != 0 {
			if l.src[l.pos] == '\n' {
				l.line += 1
			}
			l.pos += 1
		}
		if l.pos + 1 < len(l.src) && l.src[l.pos] == '/' && l.src[l.pos + 1] == '/' {
			for l.pos < len(l.src) && l.src[l.pos] != '\n' {
				l.pos += 1
			}
			continue
		}
		break
	}
	l.quoted = false
	if l.pos >= len(l.src) || l.src[l.pos] == 0 {
		l.text = ""
		l.eof = true
		return false
	}
	c := l.src[l.pos]
	if c == '"' {
		start := l.pos + 1
		end := start
		for end < len(l.src) && l.src[end] != '"' {
			if l.src[end] == '\n' {
				l.line += 1
			}
			end += 1
		}
		l.text = l.src[start:end]
		l.quoted = true
		l.pos = min(end + 1, len(l.src))
		return true
	}
	start := l.pos
	if !word && is_punctuation(c) {
		l.pos += 1
		l.text = l.src[start:l.pos]
		return true
	}
	for l.pos < len(l.src) && l.src[l.pos] > ' ' && (word || !is_punctuation(l.src[l.pos])) {
		l.pos += 1
	}
	l.text = l.src[start:l.pos]
	return true
}

is_punctuation :: proc(c: u8) -> bool {
	switch c {
	case '{', '}', '(', ')', '[', ']':
		return true
	}
	return false
}

// is reports an unquoted token with this exact text.
is :: proc(l: ^Lexer, text: string) -> bool {
	return !l.quoted && l.text == text
}

// peek_is looks at the next token without consuming it.
peek_is :: proc(l: ^Lexer, text: string) -> bool {
	ahead := l^
	return next(&ahead) && is(&ahead, text)
}

expect :: proc(l: ^Lexer, text: string) -> bool {
	return next(l) && is(l, text)
}

number :: proc(l: ^Lexer) -> (f64, bool) {
	if !next(l) {
		return 0, false
	}
	return strconv.parse_f64(l.text)
}

// numbers reads "( n n ... )" with exactly len(out) values.
numbers :: proc(l: ^Lexer, out: []f64, open := "(", close := ")") -> bool {
	expect(l, open) or_return
	return numbers_rest(l, out, close)
}

numbers_rest :: proc(l: ^Lexer, out: []f64, close := ")") -> bool {
	for &v in out {
		v = number(l) or_return
	}
	return expect(l, close)
}

// skip_block passes over "{ ... }" with balanced braces.
skip_block :: proc(l: ^Lexer) -> bool {
	expect(l, "{") or_return
	for depth := 1; depth > 0; {
		next(l) or_return
		if is(l, "{") {
			depth += 1
		} else if is(l, "}") {
			depth -= 1
		}
	}
	return true
}
