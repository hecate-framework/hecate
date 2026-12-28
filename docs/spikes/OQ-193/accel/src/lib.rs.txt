//! Proof of concept (OQ-193), not production code: the decoding of `DataRow` messages only. The session, the protocol and
//! the I/O stay in Lua on `hecate.net`; this module reads the bytes already received and builds the rows.
use mlua::prelude::*;

enum Kind {
    Text,
    TextInteger,
    TextFloat,
    TextBool,
    BinaryInteger,
    BinaryFloat,
    BinaryBool,
    /// Every other type: the driver's own decoder, a Lua function `(data, position, length)`.
    Lua(LuaFunction),
}

struct Decoder {
    kinds: Vec<Kind>,
    /// With names, a row is the finished tuple (reachable by position and by name); without, a list of values.
    names: Option<Vec<LuaString>>,
    null: LuaValue,
}

fn bad(what: &str) -> LuaError {
    LuaError::external(format!("pg_rows: {what}"))
}

fn text(bytes: &[u8]) -> LuaResult<&str> {
    std::str::from_utf8(bytes).map_err(|_| bad("a number is not text"))
}

impl LuaUserData for Decoder {
    fn add_methods<M: LuaUserDataMethods<Self>>(methods: &mut M) {
        // decode(data, position, rows, count) -> position, count: every complete `DataRow` from `position` (1-based).
        methods.add_method(
            "decode",
            |lua, this, (data, position, rows, mut count): (LuaString, usize, LuaTable, usize)| {
                let buffer = data.as_bytes();
                let mut pos = position - 1;
                let width = this.kinds.len();
                while pos + 5 <= buffer.len() && buffer[pos] == b'D' {
                    let length = u32::from_be_bytes(buffer[pos + 1..pos + 5].try_into().unwrap()) as usize;
                    let end = pos + 1 + length;
                    if end > buffer.len() {
                        break;
                    }
                    let body = buffer.get(pos + 5..end).ok_or_else(|| bad("a short message"))?;
                    if body.len() < 2 || u16::from_be_bytes([body[0], body[1]]) as usize != width {
                        return Err(bad("a DataRow does not match its RowDescription"));
                    }
                    let row = lua.create_table_with_capacity(width, if this.names.is_some() { width } else { 0 })?;
                    let mut at = 2;
                    for (i, kind) in this.kinds.iter().enumerate() {
                        let header = body.get(at..at + 4).ok_or_else(|| bad("a short row"))?;
                        let n = i32::from_be_bytes(header.try_into().unwrap());
                        at += 4;
                        let value = if n == -1 {
                            this.null.clone()
                        } else {
                            let n = usize::try_from(n).map_err(|_| bad("a negative length"))?;
                            let raw = body.get(at..at + n).ok_or_else(|| bad("a short row"))?;
                            let start = pos + 5 + at;
                            at += n;
                            match kind {
                                Kind::Text => LuaValue::String(lua.create_string(raw)?),
                                Kind::TextInteger => LuaValue::Integer(text(raw)?.parse().map_err(|_| bad("an integer"))?),
                                Kind::TextFloat => LuaValue::Number(text(raw)?.parse().map_err(|_| bad("a float"))?),
                                Kind::TextBool => LuaValue::Boolean(raw == b"t"),
                                Kind::BinaryBool => LuaValue::Boolean(raw == [1]),
                                Kind::BinaryInteger => LuaValue::Integer(match *raw {
                                    [a, b] => i16::from_be_bytes([a, b]).into(),
                                    [a, b, c, d] => i32::from_be_bytes([a, b, c, d]).into(),
                                    _ => i64::from_be_bytes(raw.try_into().map_err(|_| bad("an integer"))?),
                                }),
                                Kind::BinaryFloat => LuaValue::Number(match *raw {
                                    [a, b, c, d] => f32::from_be_bytes([a, b, c, d]).into(),
                                    _ => f64::from_be_bytes(raw.try_into().map_err(|_| bad("a float"))?),
                                }),
                                Kind::Lua(function) => function.call((&data, start + 1, n))?,
                            }
                        };
                        if let Some(names) = &this.names {
                            row.raw_set(&names[i], &value)?;
                        }
                        row.raw_set(i + 1, value)?;
                    }
                    if at != body.len() {
                        return Err(bad("trailing bytes"));
                    }
                    count += 1;
                    rows.raw_set(count, row)?;
                    pos = end;
                }
                Ok((pos + 1, count))
            },
        );
    }
}

#[mlua::lua_module]
fn pg_rows(lua: &Lua) -> LuaResult<LuaTable> {
    let module = lua.create_table()?;
    // decoder(oids, formats, names | nil, null, decoder_of(oid, format) -> function | false). `false`: left as text.
    module.set(
        "decoder",
        lua.create_function(
            |_, (oids, formats, names, null, decoder_of): (Vec<u32>, Vec<u16>, Option<Vec<LuaString>>, LuaValue, LuaFunction)| {
                let mut kinds = Vec::with_capacity(oids.len());
                for (i, &oid) in oids.iter().enumerate() {
                    let binary = formats.get(i) == Some(&1);
                    kinds.push(match (oid, binary) {
                        (25 | 1043 | 1042 | 19 | 18 | 114, _) | (3802, false) => Kind::Text,
                        (20 | 21 | 23 | 26, false) => Kind::TextInteger,
                        (20 | 21 | 23, true) => Kind::BinaryInteger,
                        (700 | 701, false) => Kind::TextFloat,
                        (700 | 701, true) => Kind::BinaryFloat,
                        (16, false) => Kind::TextBool,
                        (16, true) => Kind::BinaryBool,
                        _ => match decoder_of.call::<LuaValue>((oid, u16::from(binary)))? {
                            LuaValue::Function(function) => Kind::Lua(function),
                            _ => Kind::Text,
                        },
                    });
                }
                Ok(Decoder { kinds, names, null })
            },
        )?,
    )?;
    Ok(module)
}
