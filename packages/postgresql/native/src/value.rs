//! Parameters to the server and values from it.

use std::error::Error;

use bytes::{BufMut, BytesMut};
use fallible_iterator::FallibleIterator;
use mlua::prelude::*;
use postgres_protocol::types as wire;
use rust_decimal::Decimal;
use tokio_postgres::types::{to_sql_checked, Format, FromSql, IsNull, Kind, ToSql, Type};

use crate::error::Failure;

type BoxError = Box<dyn Error + Sync + Send>;

/// Days from 1970-01-01 to 2000-01-01, the origin of PostgreSQL dates and timestamps.
const PG_EPOCH_DAYS: i64 = 10_957;
const DAY_MICROS: i64 = 86_400_000_000;

/// A parameter. Booleans, integers, floats and `bytea` travel in binary; anything else as text, which the server parses
/// for the type it inferred.
#[derive(Debug)]
pub enum Value {
    Null,
    Bool(bool),
    Int(i64),
    Float(f64),
    Bytes(Vec<u8>),
}

impl Value {
    pub fn from_lua(value: LuaValue, null: &LuaValue) -> Result<Value, Failure> {
        if value == *null {
            return Ok(Value::Null);
        }
        match value {
            LuaValue::Nil => Ok(Value::Null),
            LuaValue::Boolean(v) => Ok(Value::Bool(v)),
            LuaValue::Integer(v) => Ok(Value::Int(v)),
            LuaValue::Number(v) => Ok(Value::Float(v)),
            LuaValue::String(v) => Ok(Value::Bytes(v.as_bytes().to_vec())),
            other => Err(Failure::new(
                "argument",
                format!("a parameter of type {} cannot be bound", other.type_name()),
            )),
        }
    }
}

fn base(ty: &Type) -> &Type {
    match ty.kind() {
        Kind::Domain(inner) => base(inner),
        _ => ty,
    }
}

fn is_integer(ty: &Type) -> bool {
    matches!(*ty, Type::INT2 | Type::INT4 | Type::INT8 | Type::OID)
}

fn is_float(ty: &Type) -> bool {
    matches!(*ty, Type::FLOAT4 | Type::FLOAT8)
}

fn put_float(ty: &Type, v: f64, out: &mut BytesMut) -> Result<(), BoxError> {
    if *ty == Type::FLOAT8 {
        out.put_f64(v);
    } else if v.is_finite() && !(v as f32).is_finite() {
        return Err("the number does not fit a real parameter".into());
    } else {
        out.put_f32(v as f32);
    }
    Ok(())
}

fn put_integer(ty: &Type, v: i64, out: &mut BytesMut) -> Result<(), BoxError> {
    let range = |_| format!("the integer does not fit the {} parameter", type_name(ty));
    match *ty {
        Type::INT2 => out.put_i16(i16::try_from(v).map_err(range)?),
        Type::INT4 => out.put_i32(i32::try_from(v).map_err(range)?),
        Type::OID => out.put_u32(u32::try_from(v).map_err(range)?),
        _ => out.put_i64(v),
    }
    Ok(())
}

impl ToSql for Value {
    fn to_sql(&self, ty: &Type, out: &mut BytesMut) -> Result<IsNull, BoxError> {
        let ty = base(ty);
        match *self {
            Value::Null => return Ok(IsNull::Yes),
            Value::Bool(v) if *ty == Type::BOOL => out.put_u8(u8::from(v)),
            Value::Bool(v) => out.put_u8(if v { b't' } else { b'f' }),
            Value::Int(v) if is_integer(ty) => put_integer(ty, v, out)?,
            Value::Int(v) if is_float(ty) => put_float(ty, v as f64, out)?,
            Value::Int(v) => out.put_slice(v.to_string().as_bytes()),
            Value::Float(v) if is_float(ty) => put_float(ty, v, out)?,
            Value::Float(v) if is_integer(ty) => {
                // 2^63 is the first float beyond the integers of 64 bits.
                if v.fract() != 0.0 || v.abs() >= 9_223_372_036_854_775_808.0 {
                    return Err("this float cannot be bound to an integer parameter".into());
                }
                put_integer(ty, v as i64, out)?;
            }
            Value::Float(v) if v.is_infinite() => {
                out.put_slice(if v > 0.0 { b"Infinity" } else { b"-Infinity" });
            }
            Value::Float(v) => out.put_slice(v.to_string().as_bytes()),
            Value::Bytes(ref v) => out.put_slice(v),
        }
        Ok(IsNull::No)
    }

    fn accepts(_: &Type) -> bool {
        true
    }

    fn encode_format(&self, ty: &Type) -> Format {
        let ty = base(ty);
        let binary = match self {
            Value::Null => true,
            Value::Bool(_) => *ty == Type::BOOL,
            Value::Int(_) | Value::Float(_) => is_integer(ty) || is_float(ty),
            Value::Bytes(_) => *ty == Type::BYTEA,
        };
        if binary {
            Format::Binary
        } else {
            Format::Text
        }
    }

    to_sql_checked!();
}

/// The SQL name of a type, for the metadata of a result.
pub fn type_name(ty: &Type) -> String {
    match ty.kind() {
        Kind::Array(element) => return format!("{}[]", type_name(element)),
        Kind::Domain(inner) => return type_name(inner),
        _ => {}
    }
    match *ty {
        Type::BOOL => "boolean",
        Type::INT2 => "smallint",
        Type::INT4 => "integer",
        Type::INT8 => "bigint",
        Type::FLOAT4 => "real",
        Type::FLOAT8 => "double precision",
        Type::BPCHAR => "character",
        Type::VARCHAR => "character varying",
        Type::TIMETZ => "time with time zone",
        Type::TIMESTAMPTZ => "timestamp with time zone",
        _ => ty.name(),
    }
    .to_string()
}

fn malformed() -> Failure {
    Failure::new(
        "protocol",
        "the server sent a value that could not be decoded",
    )
}

fn fixed<const N: usize>(raw: &[u8]) -> Result<[u8; N], Failure> {
    raw.try_into().map_err(|_| malformed())
}

/// A `numeric` as the text of an exact `Decimal`. `rust_decimal` rounds silently what it cannot hold: a scale above 28, or
/// a result whose scale is smaller than the one the server announced, is an error.
pub fn numeric(raw: &[u8]) -> Result<String, Failure> {
    let too_large = || {
        Failure::new(
            "argument",
            "a numeric value cannot be held exactly (about 28 digits): cast it with ::text",
        )
    };
    let field = |at: usize| raw.get(at..at + 2).ok_or_else(malformed);
    // Header: number of groups, weight of the first one (powers of 10000), sign, display scale.
    let weight = i16::from_be_bytes(fixed(field(2)?)?);
    let sign = u16::from_be_bytes(fixed(field(4)?)?);
    let scale = u32::from(u16::from_be_bytes(fixed(field(6)?)?));
    // NaN and the infinities have these bits set. Beyond a weight of 7 the library would panic, not fail.
    if sign & 0xC000 == 0xC000 || scale > Decimal::MAX_SCALE || weight > 7 {
        return Err(too_large());
    }
    let value = Decimal::from_sql(&Type::NUMERIC, raw).map_err(|_| too_large())?;
    if value.scale() != scale {
        return Err(too_large());
    }
    Ok(value.to_string())
}

/// (year, month, day) of a number of days since 1970-01-01 (H. Hinnant, "chrono-Compatible Low-Level Date Algorithms").
fn civil(days: i64) -> (i64, i64, i64) {
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let day = doy - (153 * mp + 2) / 5 + 1;
    let month = if mp < 10 { mp + 3 } else { mp - 9 };
    (yoe + era * 400 + i64::from(month <= 2), month, day)
}

/// `HH:MM:SS[.ffffff]` of a number of microseconds (the hours are not bounded).
fn clock(micros: u64) -> String {
    let seconds = micros / 1_000_000;
    let mut out = format!(
        "{:02}:{:02}:{:02}",
        seconds / 3600,
        seconds / 60 % 60,
        seconds % 60
    );
    if !micros.is_multiple_of(1_000_000) {
        let fraction = format!(".{:06}", micros % 1_000_000);
        out.push_str(fraction.trim_end_matches('0'));
    }
    out
}

/// The offset of a `timetz`, sent in seconds west of Greenwich.
fn zone(west: i32) -> String {
    let sign = if west > 0 { '-' } else { '+' };
    let s = west.unsigned_abs();
    let mut out = format!("{sign}{:02}", s / 3600);
    if !s.is_multiple_of(3600) {
        out.push_str(&format!(":{:02}", s / 60 % 60));
    }
    if !s.is_multiple_of(60) {
        out.push_str(&format!(":{:02}", s % 60));
    }
    out
}

/// The text of an `interval` in the `postgres` style of the server.
pub fn interval(micros: i64, days: i32, months: i32) -> String {
    match (micros, days, months) {
        (i64::MAX, i32::MAX, i32::MAX) => return "infinity".into(),
        (i64::MIN, i32::MIN, i32::MIN) => return "-infinity".into(),
        _ => {}
    }
    let mut parts: Vec<String> = Vec::new();
    let mut before = false;
    for (value, unit) in [(months / 12, "year"), (months % 12, "mon"), (days, "day")] {
        if value != 0 {
            let plus = if before && value > 0 { "+" } else { "" };
            let s = if value == 1 { "" } else { "s" };
            parts.push(format!("{plus}{value} {unit}{s}"));
            before = value < 0;
        }
    }
    if parts.is_empty() || micros != 0 {
        let sign = if micros < 0 {
            "-"
        } else if before {
            "+"
        } else {
            ""
        };
        parts.push(format!("{sign}{}", clock(micros.unsigned_abs())));
    }
    parts.join(" ")
}

/// The text the server would show for a date the Lua value classes cannot hold (year before 1 or after 9999).
fn date_text(year: i64, month: i64, day: i64) -> (String, &'static str) {
    let (year, era) = if year <= 0 {
        (1 - year, " BC")
    } else {
        (year, "")
    };
    (format!("{year:04}-{month:02}-{day:02}"), era)
}

/// The text of one bound of a range, as the server writes it (timestamps with a time zone in UTC).
fn bound(element: &Type, raw: &[u8]) -> Result<String, Failure> {
    Ok(match *element {
        Type::INT4 => i32::from_be_bytes(fixed(raw)?).to_string(),
        Type::INT8 => i64::from_be_bytes(fixed(raw)?).to_string(),
        Type::NUMERIC => numeric(raw)?,
        Type::DATE => match i32::from_be_bytes(fixed(raw)?) {
            i32::MAX => "infinity".into(),
            i32::MIN => "-infinity".into(),
            days => {
                let (y, m, d) = civil(i64::from(days) + PG_EPOCH_DAYS);
                let (date, era) = date_text(y, m, d);
                format!("{date}{era}")
            }
        },
        Type::TIMESTAMP | Type::TIMESTAMPTZ => match i64::from_be_bytes(fixed(raw)?) {
            i64::MAX => "infinity".into(),
            i64::MIN => "-infinity".into(),
            micros => {
                let (y, m, d) = civil(micros.div_euclid(DAY_MICROS) + PG_EPOCH_DAYS);
                let (date, era) = date_text(y, m, d);
                let time = clock(micros.rem_euclid(DAY_MICROS).unsigned_abs());
                let zone = if *element == Type::TIMESTAMPTZ {
                    "+00"
                } else {
                    ""
                };
                format!("{date} {time}{zone}{era}")
            }
        },
        _ => {
            let message = format!(
                "ranges of {} are not supported: cast the column with ::text",
                element.name()
            );
            return Err(Failure::new("argument", message));
        }
    })
}

/// `[1,5)`, `(,"2024-01-01 00:00:00")`, `empty`: a bound holding a space is quoted, as the server does.
fn range(element: &Type, raw: &[u8]) -> Result<String, Failure> {
    let side = |edge: wire::RangeBound<Option<&[u8]>>| -> Result<(bool, String), Failure> {
        let (inclusive, value) = match edge {
            wire::RangeBound::Inclusive(value) => (true, value),
            wire::RangeBound::Exclusive(value) => (false, value),
            wire::RangeBound::Unbounded => return Ok((false, String::new())),
        };
        let out = bound(element, value.ok_or_else(malformed)?)?;
        Ok(if out.contains(' ') {
            (inclusive, format!("\"{out}\""))
        } else {
            (inclusive, out)
        })
    };
    match wire::range_from_sql(raw).map_err(|_| malformed())? {
        wire::Range::Empty => Ok("empty".into()),
        wire::Range::Nonempty(lower, upper) => {
            let (from, lower) = side(lower)?;
            let (to, upper) = side(upper)?;
            let (open, close) = (if from { '[' } else { '(' }, if to { ']' } else { ')' });
            Ok(format!("{open}{lower},{upper}{close}"))
        }
    }
}

/// A count, then each range preceded by its length.
fn multirange(element: &Type, raw: &[u8]) -> Result<String, Failure> {
    let mut rest = raw.get(4..).ok_or_else(malformed)?;
    let mut ranges = Vec::new();
    for _ in 0..u32::from_be_bytes(fixed(&raw[..4])?) {
        let length = u32::from_be_bytes(fixed(rest.get(..4).ok_or_else(malformed)?)?) as usize;
        let one = rest.get(4..4 + length).ok_or_else(malformed)?;
        ranges.push(range(element, one)?);
        rest = &rest[4 + length..];
    }
    Ok(format!("{{{}}}", ranges.join(",")))
}

/// An address, with its mask length unless it names one host (`cidr` always shows it).
fn inet(cidr: bool, raw: &[u8]) -> Result<String, Failure> {
    let value = wire::inet_from_sql(raw).map_err(|_| malformed())?;
    let (address, mask) = (value.addr(), value.netmask());
    let host = if address.is_ipv4() { 32 } else { 128 };
    Ok(if cidr || mask != host {
        format!("{address}/{mask}")
    } else {
        address.to_string()
    })
}

fn text(lua: &Lua, bytes: &[u8]) -> LuaResult<LuaValue> {
    Ok(LuaValue::String(lua.create_string(bytes)?))
}

/// The Lua functions that build the values of `hecate.sql`, and its NULL.
pub struct Constructors {
    pub null: LuaValue,
    date: LuaFunction,
    timestamp: LuaFunction,
    decimal: LuaFunction,
    uuid: LuaFunction,
}

/// Why a value could not be given to Lua: an error to report, or a Lua error (memory, a constructor).
pub enum DecodeError {
    Value(Failure),
    Lua(LuaError),
}

impl From<Failure> for DecodeError {
    fn from(failure: Failure) -> Self {
        DecodeError::Value(failure)
    }
}

impl From<LuaError> for DecodeError {
    fn from(error: LuaError) -> Self {
        DecodeError::Lua(error)
    }
}

impl Constructors {
    pub fn new(table: &LuaTable) -> LuaResult<Self> {
        Ok(Constructors {
            null: table.get("null")?,
            date: table.get("date")?,
            timestamp: table.get("timestamp")?,
            decimal: table.get("decimal")?,
            uuid: table.get("uuid")?,
        })
    }

    /// A value received in the binary format.
    pub fn decode(&self, lua: &Lua, ty: &Type, raw: &[u8]) -> Result<LuaValue, DecodeError> {
        match ty.kind() {
            Kind::Domain(inner) => return self.decode(lua, inner, raw),
            Kind::Array(element) => return self.array(lua, element, raw),
            Kind::Enum(_) => return Ok(text(lua, raw)?),
            Kind::Range(element) => return Ok(text(lua, range(element, raw)?.as_bytes())?),
            Kind::Multirange(element) => {
                return Ok(text(lua, multirange(element, raw)?.as_bytes())?)
            }
            _ => {}
        }
        let value = match *ty {
            Type::BOOL => LuaValue::Boolean(fixed::<1>(raw)? != [0]),
            Type::INT2 => LuaValue::Integer(i16::from_be_bytes(fixed(raw)?).into()),
            Type::INT4 => LuaValue::Integer(i32::from_be_bytes(fixed(raw)?).into()),
            Type::INT8 => LuaValue::Integer(i64::from_be_bytes(fixed(raw)?)),
            Type::OID => LuaValue::Integer(u32::from_be_bytes(fixed(raw)?).into()),
            Type::FLOAT4 => LuaValue::Number(f32::from_be_bytes(fixed(raw)?).into()),
            Type::FLOAT8 => LuaValue::Number(f64::from_be_bytes(fixed(raw)?)),
            Type::TEXT
            | Type::VARCHAR
            | Type::BPCHAR
            | Type::NAME
            | Type::CHAR
            | Type::UNKNOWN
            | Type::JSON
            | Type::BYTEA => text(lua, raw)?,
            // `pg_sleep`, `pg_notify` and the advisory locks return `void`.
            Type::VOID => text(lua, b"")?,
            // The first byte is the version of the binary format.
            Type::JSONB => match raw.split_first() {
                Some((1, json)) => text(lua, json)?,
                _ => return Err(malformed().into()),
            },
            Type::NUMERIC => self.decimal.call(numeric(raw)?)?,
            Type::UUID => {
                let n = u128::from_be_bytes(fixed(raw)?);
                let h = format!("{n:032x}");
                self.uuid.call(format!(
                    "{}-{}-{}-{}-{}",
                    &h[..8],
                    &h[8..12],
                    &h[12..16],
                    &h[16..20],
                    &h[20..]
                ))?
            }
            Type::DATE => match i32::from_be_bytes(fixed(raw)?) {
                i32::MAX => text(lua, b"infinity")?,
                i32::MIN => text(lua, b"-infinity")?,
                days => {
                    let (y, m, d) = civil(i64::from(days) + PG_EPOCH_DAYS);
                    if (1..=9999).contains(&y) {
                        self.date.call((y, m, d))?
                    } else {
                        let (date, era) = date_text(y, m, d);
                        text(lua, format!("{date}{era}").as_bytes())?
                    }
                }
            },
            Type::TIMESTAMP => self.timestamp(lua, i64::from_be_bytes(fixed(raw)?), None)?,
            Type::TIMESTAMPTZ => self.timestamp(lua, i64::from_be_bytes(fixed(raw)?), Some(0))?,
            Type::TIME => text(
                lua,
                clock(i64::from_be_bytes(fixed(raw)?).unsigned_abs()).as_bytes(),
            )?,
            Type::TIMETZ => {
                let raw = fixed::<12>(raw)?;
                let micros = i64::from_be_bytes(fixed(&raw[..8])?);
                let west = i32::from_be_bytes(fixed(&raw[8..])?);
                text(
                    lua,
                    format!("{}{}", clock(micros.unsigned_abs()), zone(west)).as_bytes(),
                )?
            }
            Type::INET | Type::CIDR => text(lua, inet(*ty == Type::CIDR, raw)?.as_bytes())?,
            Type::INTERVAL => {
                let raw = fixed::<16>(raw)?;
                let micros = i64::from_be_bytes(fixed(&raw[..8])?);
                let days = i32::from_be_bytes(fixed(&raw[8..12])?);
                let months = i32::from_be_bytes(fixed(&raw[12..])?);
                text(lua, interval(micros, days, months).as_bytes())?
            }
            _ => {
                let message = format!(
                    "values of type {} are not supported: cast the column with ::text",
                    ty.name()
                );
                return Err(Failure::new("argument", message).into());
            }
        };
        Ok(value)
    }

    fn timestamp(
        &self,
        lua: &Lua,
        micros: i64,
        offset: Option<i64>,
    ) -> Result<LuaValue, DecodeError> {
        match micros {
            i64::MAX => return Ok(text(lua, b"infinity")?),
            i64::MIN => return Ok(text(lua, b"-infinity")?),
            _ => {}
        }
        let (y, m, d) = civil(micros.div_euclid(DAY_MICROS) + PG_EPOCH_DAYS);
        let t = micros.rem_euclid(DAY_MICROS);
        if !(1..=9999).contains(&y) {
            let (date, era) = date_text(y, m, d);
            let zone = if offset.is_some() { "+00" } else { "" };
            let out = format!("{date} {}{zone}{era}", clock(t.unsigned_abs()));
            return Ok(text(lua, out.as_bytes())?);
        }
        let second = if t % 1_000_000 == 0 {
            LuaValue::Integer(t / 1_000_000 % 60)
        } else {
            LuaValue::Number((t % 60_000_000) as f64 / 1e6)
        };
        let (hour, minute) = (t / 3_600_000_000, t / 60_000_000 % 60);
        Ok(self
            .timestamp
            .call((y, m, d, hour, minute, second, offset))?)
    }

    /// Nested lists, one level per dimension. The server bounds nothing here that is trusted: no size is preallocated.
    fn array(&self, lua: &Lua, element: &Type, raw: &[u8]) -> Result<LuaValue, DecodeError> {
        let array = wire::array_from_sql(raw).map_err(|_| malformed())?;
        let lengths = lengths(&array)?;
        let mut values = array.values();
        if lengths.is_empty() || lengths.contains(&0) {
            return Ok(LuaValue::Table(lua.create_table()?));
        }
        self.list(lua, element, &lengths, &mut values)
    }

    fn list(
        &self,
        lua: &Lua,
        element: &Type,
        lengths: &[usize],
        values: &mut wire::ArrayValues<'_>,
    ) -> Result<LuaValue, DecodeError> {
        let list = lua.create_table()?;
        for index in 1..=lengths[0] {
            let value = if lengths.len() > 1 {
                self.list(lua, element, &lengths[1..], values)?
            } else {
                match next(values)?.ok_or_else(malformed)? {
                    Some(raw) => self.decode(lua, element, raw)?,
                    None => self.null.clone(),
                }
            };
            list.raw_set(index, value)?;
        }
        Ok(LuaValue::Table(list))
    }
}

/// The length of each dimension. Lists nest by recursion: more dimensions than a PostgreSQL array can have (`MAXDIM`)
/// are refused, or a hostile server could exhaust the stack.
fn lengths(array: &wire::Array<'_>) -> Result<Vec<usize>, Failure> {
    let mut lengths = Vec::new();
    let mut dimensions = array.dimensions();
    while let Some(dimension) = next(&mut dimensions)? {
        if lengths.len() == 6 {
            return Err(malformed());
        }
        lengths.push(usize::try_from(dimension.len).map_err(|_| malformed())?);
    }
    Ok(lengths)
}

fn next<I: FallibleIterator>(iterator: &mut I) -> Result<Option<I::Item>, Failure> {
    iterator.next().map_err(|_| malformed())
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The binary format of a `numeric`: header, then groups of four decimal digits.
    fn wire(weight: i16, sign: u16, scale: u16, groups: &[u16]) -> Vec<u8> {
        let count = u16::try_from(groups.len()).unwrap_or(u16::MAX);
        let header = [count, weight.cast_unsigned(), sign, scale];
        let words = header.iter().chain(groups);
        words.flat_map(|w| w.to_be_bytes()).collect()
    }

    fn held(raw: &[u8]) -> Option<String> {
        numeric(raw).ok()
    }

    #[test]
    fn numeric_is_exact_or_refused() {
        assert_eq!(
            held(&wire(0, 0x4000, 2, &[12, 3400])),
            Some("-12.34".to_string())
        );
        assert_eq!(held(&wire(0, 0, 3, &[])), Some("0.000".to_string()));
        // 1e-28 is held, 1e-29 is not.
        assert!(held(&wire(-7, 0, 28, &[1])).is_some());
        assert_eq!(held(&wire(-8, 0, 29, &[1000])), None);
        // 2^96 - 1 is the largest value; one more, and a weight the library panics on, are refused.
        let largest = [7, 9228, 1625, 1426, 4337, 5935, 4395, 335];
        assert_eq!(
            held(&wire(7, 0, 0, &largest)),
            Some("79228162514264337593543950335".to_string())
        );
        let mut beyond = largest;
        beyond[7] = 336;
        assert_eq!(held(&wire(7, 0, 0, &beyond)), None);
        assert_eq!(held(&wire(8, 0, 0, &[1])), None);
        // More digits than 96 bits hold at this scale: the library would round.
        let long = [7, 9228, 1625, 1426, 4337, 5935, 4395, 336];
        assert_eq!(held(&wire(0, 0, 28, &long)), None);
        for special in [0xC000, 0xD000, 0xF000] {
            assert_eq!(held(&wire(0, special, 0, &[])), None);
        }
        assert_eq!(held(&[0, 1]), None);
    }

    #[test]
    fn intervals_read_as_the_server_writes_them() {
        assert_eq!(interval(0, 0, 0), "00:00:00");
        assert_eq!(
            interval(14_706_500_000, 3, 14),
            "1 year 2 mons 3 days 04:05:06.5"
        );
        assert_eq!(interval(-3_600_000_000, 1, -1), "-1 mons +1 day -01:00:00");
        assert_eq!(interval(0, -2, 0), "-2 days");
    }

    #[test]
    fn arrays_have_at_most_six_dimensions() {
        let array = |dimensions: i32| {
            let mut raw: Vec<u8> = [dimensions, 0, 23]
                .iter()
                .flat_map(|v| v.to_be_bytes())
                .collect();
            for _ in 0..dimensions {
                raw.extend([1i32, 1].iter().flat_map(|v| v.to_be_bytes()));
            }
            lengths(&wire::array_from_sql(&raw).map_err(|_| malformed())?)
        };
        assert_eq!(array(6).map(|l| l.len()).ok(), Some(6));
        assert!(array(7).is_err());
        assert!(array(1_000_000).is_err());
    }

    #[test]
    fn parameters_are_range_checked() {
        let mut out = BytesMut::new();
        assert!(Value::Int(40_000).to_sql(&Type::INT2, &mut out).is_err());
        assert!(Value::Float(1.5).to_sql(&Type::INT4, &mut out).is_err());
        assert!(Value::Float(1e300).to_sql(&Type::FLOAT4, &mut out).is_err());
        assert!(matches!(
            Value::Int(1).encode_format(&Type::NUMERIC),
            Format::Text
        ));
    }
}
