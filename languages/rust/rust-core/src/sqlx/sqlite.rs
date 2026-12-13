use ::sqlx::{
    Database, TypeInfo, ValueRef,
    decode::Decode as SqlxDecode,
    encode::{Encode as SqlxEncode, IsNull},
    error::BoxDynError,
    types::Type as SqlxType,
};
use sqlx_sqlite::{Sqlite, SqliteTypeInfo, SqliteValueRef};

use super::{Json, parse_sql_timestamp};
use crate::{Decode, Encode, Timestamp};

// --- Json<T> ---

// A column declared as `JSON` has NUMERIC affinity in SQLite, so a JSON document that is a bare
// number (e.g. `1.5` or `42`) is stored as `REAL` / `INTEGER` instead of `TEXT`. SQLite keeps the
// full value when it does that, so those storage classes are accepted too and converted back to
// JSON text before decoding.

impl<T: ?Sized> SqlxType<Sqlite> for Json<T> {
    fn type_info() -> SqliteTypeInfo {
        <str as SqlxType<Sqlite>>::type_info()
    }

    fn compatible(ty: &SqliteTypeInfo) -> bool {
        <&str as SqlxType<Sqlite>>::compatible(ty)
            || <i64 as SqlxType<Sqlite>>::compatible(ty)
            || <f64 as SqlxType<Sqlite>>::compatible(ty)
    }
}

impl<T: Encode + ?Sized> SqlxEncode<'_, Sqlite> for Json<T> {
    fn encode_by_ref(
        &self,
        buf: &mut <Sqlite as Database>::ArgumentBuffer,
    ) -> Result<IsNull, BoxDynError> {
        let json = crate::json::to_string(&self.0)?;
        <String as SqlxEncode<Sqlite>>::encode(json, buf)
    }
}

impl<'r, T: Decode> SqlxDecode<'r, Sqlite> for Json<T> {
    fn decode(value: SqliteValueRef<'r>) -> Result<Self, BoxDynError> {
        let result = match value.type_info().name() {
            "INTEGER" => {
                let n = <i64 as SqlxDecode<Sqlite>>::decode(value)?;
                crate::json::from_str(&n.to_string())
            }
            "REAL" => {
                let n = <f64 as SqlxDecode<Sqlite>>::decode(value)?;
                // arri's float formatting writes the shortest digits that round trip
                crate::json::from_str(&crate::json::to_string(&n)?)
            }
            _ => crate::json::from_str(<&str as SqlxDecode<Sqlite>>::decode(value)?),
        };
        result.map(Json).map_err(Into::into)
    }
}

// --- Timestamp ---

impl SqlxType<Sqlite> for Timestamp {
    fn type_info() -> SqliteTypeInfo {
        <str as SqlxType<Sqlite>>::type_info()
    }

    fn compatible(ty: &SqliteTypeInfo) -> bool {
        matches!(ty.name(), "DATETIME" | "TEXT" | "INTEGER" | "REAL")
    }
}

impl SqlxEncode<'_, Sqlite> for Timestamp {
    fn encode_by_ref(
        &self,
        buf: &mut <Sqlite as Database>::ArgumentBuffer,
    ) -> Result<IsNull, BoxDynError> {
        <String as SqlxEncode<Sqlite>>::encode(format_sqlite_timestamp(self), buf)
    }
}

/// Format as a fixed-width UTC RFC 3339 timestamp (`YYYY-MM-DDTHH:MM:SS.fffffffffZ`) so SQLite
/// lexicographical `TEXT` comparisons (`ORDER BY`, `<`, `>`, `BETWEEN`) match chronological order.
fn format_sqlite_timestamp(ts: &Timestamp) -> String {
    let (year, month, day, hour, minute, second, nanos) = ts.utc_components();
    format!("{year:04}-{month:02}-{day:02}T{hour:02}:{minute:02}:{second:02}.{nanos:09}Z")
}

impl<'r> SqlxDecode<'r, Sqlite> for Timestamp {
    fn decode(value: SqliteValueRef<'r>) -> Result<Self, BoxDynError> {
        match value.type_info().name() {
            "TEXT" | "DATETIME" => {
                let s = <&str as SqlxDecode<Sqlite>>::decode(value)?;
                parse_sql_timestamp(s, true).map_err(Into::into)
            }
            "INTEGER" => {
                let secs = <i64 as SqlxDecode<Sqlite>>::decode(value)?;
                Timestamp::from_unix(secs, 0).map_err(Into::into)
            }
            "REAL" => {
                let julian = <f64 as SqlxDecode<Sqlite>>::decode(value)?;
                decode_julian_day(julian)
            }
            other => Err(format!("cannot decode Timestamp from SQLite {other} value").into()),
        }
    }
}

fn decode_julian_day(julian: f64) -> Result<Timestamp, BoxDynError> {
    const EPOCH_IN_JULIAN_DAYS: f64 = 2_440_587.5;
    const MILLIS_IN_DAY: f64 = 86_400_000.0;
    let millis = ((julian - EPOCH_IN_JULIAN_DAYS) * MILLIS_IN_DAY).round();
    if !millis.is_finite() || millis < i64::MIN as f64 || millis >= i64::MAX as f64 {
        return Err(format!("invalid SQLite Julian day timestamp: {julian}").into());
    }
    Timestamp::from_unix_millis(millis as i64).map_err(Into::into)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn format_sqlite_timestamp_normalizes_utc_and_fraction_width() {
        // Non-UTC offset converts to UTC
        let offset = Timestamp::parse("2001-01-01T08:00:00-08:00").unwrap();
        let utc_earlier = Timestamp::parse("2001-01-01T10:00:00Z").unwrap();
        assert_eq!(
            format_sqlite_timestamp(&offset),
            "2001-01-01T16:00:00.000000000Z"
        );
        assert_eq!(
            format_sqlite_timestamp(&utc_earlier),
            "2001-01-01T10:00:00.000000000Z"
        );
        assert!(format_sqlite_timestamp(&utc_earlier) < format_sqlite_timestamp(&offset));

        // Varying subsecond precision always uses 9 digits so text order matches chronological order
        let zero = Timestamp::parse("2001-01-01T16:00:00.000Z").unwrap();
        let one_ns = Timestamp::parse("2001-01-01T16:00:00.000000001Z").unwrap();
        let one_us = Timestamp::parse("2001-01-01T16:00:00.000001Z").unwrap();
        let one_ms = Timestamp::parse("2001-01-01T16:00:00.001Z").unwrap();
        let formatted = [zero, one_ns, one_us, one_ms]
            .iter()
            .map(format_sqlite_timestamp)
            .collect::<Vec<_>>();
        assert_eq!(
            formatted,
            vec![
                "2001-01-01T16:00:00.000000000Z",
                "2001-01-01T16:00:00.000000001Z",
                "2001-01-01T16:00:00.000001000Z",
                "2001-01-01T16:00:00.001000000Z",
            ]
        );
        assert!(formatted.is_sorted());
    }
}
