use regex::Regex;

pub(crate) const REGEX_PROFILE: &str = "praxo-re2-portable-v1";
const MAX_REPEAT: u32 = 1000;

pub(crate) fn compile(pattern: &str) -> Result<Regex, String> {
    let translated = translate(pattern)?;
    Regex::new(&translated).map_err(|error| format!("{REGEX_PROFILE}: {error}"))
}

fn translate(pattern: &str) -> Result<String, String> {
    let chars: Vec<char> = pattern.chars().collect();
    let mut out = String::new();
    let mut index = 0;
    let mut depth = 0usize;
    let mut can_quantify = false;
    while index < chars.len() {
        let ch = chars[index];
        if ch == '\\' {
            let (token, next) = escape(&chars, index, false)?;
            out.push_str(&token);
            index = next;
            can_quantify = true;
        } else if ch == '[' {
            let (token, next) = char_class(&chars, index)?;
            out.push_str(&token);
            index = next;
            can_quantify = true;
        } else if ch == '(' {
            if starts_with(&chars, index, "(?:") {
                out.push_str("(?:");
                index += 3;
            } else if chars.get(index + 1) == Some(&'?') {
                return Err("unsupported regex syntax: '(?' construct".to_string());
            } else {
                out.push('(');
                index += 1;
            }
            depth += 1;
            can_quantify = false;
        } else if ch == ')' {
            if depth == 0 {
                return Err("unbalanced ')'".to_string());
            }
            depth -= 1;
            out.push(')');
            index += 1;
            can_quantify = true;
        } else if ch == '|' {
            out.push('|');
            index += 1;
            can_quantify = false;
        } else if matches!(ch, '*' | '+' | '?') {
            if !can_quantify {
                return Err("quantifier has no target".to_string());
            }
            out.push(ch);
            index += 1;
            index = optional_lazy(&chars, index, &mut out)?;
            can_quantify = false;
        } else if ch == '{' {
            let (quantifier, next) = quantifier(&chars, index)?;
            if !can_quantify {
                return Err("quantifier has no target".to_string());
            }
            out.push_str(&quantifier);
            index = next;
            index = optional_lazy(&chars, index, &mut out)?;
            can_quantify = false;
        } else if ch == '^' {
            out.push_str("\\A");
            index += 1;
            can_quantify = false;
        } else if ch == '$' {
            out.push_str("\\z");
            index += 1;
            can_quantify = false;
        } else if ch == '.' {
            out.push('.');
            index += 1;
            can_quantify = true;
        } else if ch == ']' {
            return Err("unmatched ']'".to_string());
        } else {
            out.push(ch);
            index += 1;
            can_quantify = true;
        }
    }
    if depth != 0 {
        return Err("unbalanced '('".to_string());
    }
    Ok(out)
}

fn starts_with(chars: &[char], index: usize, prefix: &str) -> bool {
    let mut position = index;
    for expected in prefix.chars() {
        if chars.get(position) != Some(&expected) {
            return false;
        }
        position += 1;
    }
    true
}

fn optional_lazy(
    chars: &[char],
    index: usize,
    out: &mut String,
) -> Result<usize, String> {
    if chars.get(index) == Some(&'?') {
        out.push('?');
        return Ok(index + 1);
    }
    if chars.get(index) == Some(&'+') {
        return Err("possessive quantifiers are unsupported".to_string());
    }
    Ok(index)
}

fn quantifier(chars: &[char], index: usize) -> Result<(String, usize), String> {
    let mut cursor = index + 1;
    let start_min = cursor;
    while cursor < chars.len() && chars[cursor].is_ascii_digit() {
        cursor += 1;
    }
    if cursor == start_min {
        return Err("invalid '{' quantifier".to_string());
    }
    let min_text: String = chars[start_min..cursor].iter().collect();
    let minimum: u32 = min_text
        .parse()
        .map_err(|_| "invalid repeat count".to_string())?;
    let mut maximum = Some(minimum);
    if chars.get(cursor) == Some(&',') {
        cursor += 1;
        let start_max = cursor;
        while cursor < chars.len() && chars[cursor].is_ascii_digit() {
            cursor += 1;
        }
        maximum = if cursor > start_max {
            let max_text: String = chars[start_max..cursor].iter().collect();
            Some(
                max_text
                    .parse()
                    .map_err(|_| "invalid repeat count".to_string())?,
            )
        } else {
            None
        };
    }
    if chars.get(cursor) != Some(&'}') {
        return Err("unterminated '{' quantifier".to_string());
    }
    if minimum > MAX_REPEAT || maximum.is_some_and(|max| max > MAX_REPEAT) {
        return Err(format!("repeat count exceeds {MAX_REPEAT}"));
    }
    if let Some(max) = maximum {
        if max < minimum {
            return Err("invalid repeat range".to_string());
        }
    }
    let text: String = chars[index..=cursor].iter().collect();
    Ok((text, cursor + 1))
}

fn escape(chars: &[char], index: usize, in_class: bool) -> Result<(String, usize), String> {
    let Some(&ch) = chars.get(index + 1) else {
        return Err("trailing backslash".to_string());
    };
    let shorthand = match ch {
        'd' => Some(("[0-9]", "0-9")),
        'D' => Some(("[^0-9]", "")),
        'w' => Some(("[0-9A-Za-z_]", "0-9A-Za-z_")),
        'W' => Some(("[^0-9A-Za-z_]", "")),
        's' => Some(("[\\t\\n\\f\\r ]", "\\t\\n\\f\\r ")),
        'S' => Some(("[^\\t\\n\\f\\r ]", "")),
        _ => None,
    };
    if let Some((outside, inside)) = shorthand {
        if in_class {
            if inside.is_empty() {
                return Err(format!(
                    "unsupported negated shorthand '\\{ch}' inside character class"
                ));
            }
            return Ok((inside.to_string(), index + 2));
        }
        return Ok((outside.to_string(), index + 2));
    }
    if matches!(ch, 'b' | 'B') {
        if in_class {
            return Err("unsupported word boundary inside character class".to_string());
        }
        return Ok((format!("(?-u:\\{ch})"), index + 2));
    }
    match ch {
        'n' => return Ok(("\\n".to_string(), index + 2)),
        'r' => return Ok(("\\r".to_string(), index + 2)),
        't' => return Ok(("\\t".to_string(), index + 2)),
        'f' => return Ok(("\\f".to_string(), index + 2)),
        'x' => {
            let high = chars.get(index + 2).copied();
            let low = chars.get(index + 3).copied();
            if !matches!(high, Some(value) if value.is_ascii_hexdigit())
                || !matches!(low, Some(value) if value.is_ascii_hexdigit())
            {
                return Err("invalid hex escape".to_string());
            }
            let text: String = chars[index..index + 4].iter().collect();
            return Ok((text, index + 4));
        }
        _ => {}
    }
    if ch.is_alphanumeric() || ch == '_' {
        return Err(format!("unsupported regex escape '\\{ch}'"));
    }
    let token = if in_class {
        if matches!(ch, '[' | ']' | '\\' | '^' | '-') {
            format!("\\{ch}")
        } else {
            ch.to_string()
        }
    } else if matches!(
        ch,
        '.' | '[' | ']' | '{' | '}' | '(' | ')' | '*' | '+' | '?' | '^' | '$' | '|' | '\\'
    ) {
        format!("\\{ch}")
    } else {
        ch.to_string()
    };
    Ok((token, index + 2))
}

fn char_class(chars: &[char], index: usize) -> Result<(String, usize), String> {
    let mut out = String::from("[");
    let mut cursor = index + 1;
    if chars.get(cursor) == Some(&'^') {
        out.push('^');
        cursor += 1;
    }
    let mut content = false;
    while cursor < chars.len() {
        let ch = chars[cursor];
        if ch == ']' {
            if !content {
                return Err("empty character class or unescaped ']'".to_string());
            }
            out.push(']');
            return Ok((out, cursor + 1));
        }
        if ch == '\\' {
            let (token, next) = escape(chars, cursor, true)?;
            out.push_str(&token);
            cursor = next;
        } else if ch == '[' {
            out.push_str("\\[");
            cursor += 1;
        } else {
            out.push(ch);
            cursor += 1;
        }
        content = true;
    }
    Err("unterminated character class".to_string())
}
