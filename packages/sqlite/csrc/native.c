/*
 * hecate.sqlite.native: a thin binding of the SQLite C API (https://sqlite.org/c3ref/intro.html), the amalgamation
 * vendored in csrc/vendor. This is the synchronous layer: it blocks the calling thread for the time of a call, so a
 * connection is only ever used from a place where blocking is allowed (the thread pool, in a later step).
 *
 * Handles: a connection and a statement are full userdata with a metatable. A statement keeps its connection alive
 * (user value 1), so the connection is closed after its statements whatever the order of collection. `__gc` and `__close`
 * release a handle that was not closed; `close` and `finalize` are idempotent.
 *
 * Threading: SQLite is compiled with SQLITE_THREADSAFE=1 (serialized) and every connection is opened with
 * SQLITE_OPEN_FULLMUTEX (https://sqlite.org/threadsafe.html, sections 1 and 2), so a handle that moves between
 * threads is safe even if two calls overlap. This binding touches the Lua state only from the thread that called it.
 *
 * Errors: a function that fails returns `nil, message, code` where `code` is the extended result code
 * (https://sqlite.org/rescode.html, section 2). A misuse of the binding (wrong argument type, closed handle) raises
 * a Lua error.
 *
 * Values (https://sqlite.org/datatype3.html, section 1): NULL <-> nil, INTEGER <-> integer, REAL <-> float,
 * TEXT <-> string, BLOB <-> string (`column_type` tells them apart; `bind_blob` binds a blob, `bind` a text).
 * A boolean binds as the integer 0 or 1 (SQLite has no boolean type, datatype3 section 2.1).
 */
#include <limits.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "lauxlib.h"
#include "lua.h"
#include "vendor/sqlite3.h"

#define CONNECTION_METATABLE "hecate.sqlite.native.connection"
#define STATEMENT_METATABLE "hecate.sqlite.native.statement"

typedef struct {
  sqlite3 *db;
} connection;

typedef struct {
  sqlite3_stmt *stmt;
  sqlite3 *db; /* borrowed: the connection is kept alive by the user value */
} statement;

static int push_failure(lua_State *L, sqlite3 *db, int code) {
  lua_pushnil(L);
  lua_pushstring(L, db ? sqlite3_errmsg(db) : sqlite3_errstr(code));
  lua_pushinteger(L, db ? sqlite3_extended_errcode(db) : code);
  return 3;
}

static connection *check_connection(lua_State *L, int index) {
  connection *c = (connection *)luaL_checkudata(L, index, CONNECTION_METATABLE);
  if (!c->db) luaL_error(L, "the connection is closed");
  return c;
}

static statement *check_statement(lua_State *L, int index) {
  statement *s = (statement *)luaL_checkudata(L, index, STATEMENT_METATABLE);
  if (!s->stmt) luaL_error(L, "the statement is finalized");
  return s;
}

/* A string argument without an embedded NUL (SQLite reads up to the first one: what follows would be silently ignored). */
static const char *check_cstring(lua_State *L, int arg, size_t *length) {
  size_t len;
  const char *text = luaL_checklstring(L, arg, &len);
  luaL_argcheck(L, strlen(text) == len, arg, "must not contain a NUL byte");
  if (length) *length = len;
  return text;
}

/* native.open(path [, flags]) -> connection | nil, message, code. flags: SQLITE_OPEN_* (default read-write, create). */
static int native_open(lua_State *L) {
  const char *path = check_cstring(L, 1, NULL);
  lua_Integer wanted = luaL_optinteger(L, 2, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE);
  luaL_argcheck(L, wanted >= 0 && wanted <= INT_MAX, 2, "flags out of range");
  int flags = (int)wanted;
  connection *c = (connection *)lua_newuserdatauv(L, sizeof(connection), 0);
  c->db = NULL;
  luaL_setmetatable(L, CONNECTION_METATABLE);
  int rc = sqlite3_open_v2(path, &c->db, flags | SQLITE_OPEN_FULLMUTEX, NULL);
  if (rc != SQLITE_OK) {
    int code = c->db ? sqlite3_extended_errcode(c->db) : rc;
    const char *message = c->db ? sqlite3_errmsg(c->db) : sqlite3_errstr(rc);
    lua_pushnil(L);
    lua_pushstring(L, message);
    lua_pushinteger(L, code);
    sqlite3_close_v2(c->db);
    c->db = NULL;
    return 3;
  }
  sqlite3_extended_result_codes(c->db, 1);
  return 1;
}

static int connection_close(lua_State *L) {
  connection *c = (connection *)luaL_checkudata(L, 1, CONNECTION_METATABLE);
  if (c->db) {
    /* close_v2: a statement not yet finalized turns the connection into a zombie closed with its last statement. */
    sqlite3_close_v2(c->db);
    c->db = NULL;
  }
  return 0;
}

/* connection:exec(sql) -> true | nil, message, code. Runs every statement of `sql`, discarding rows. */
static int connection_exec(lua_State *L) {
  connection *c = check_connection(L, 1);
  const char *sql = check_cstring(L, 2, NULL);
  int rc = sqlite3_exec(c->db, sql, NULL, NULL, NULL);
  if (rc != SQLITE_OK) return push_failure(L, c->db, rc);
  lua_pushboolean(L, 1);
  return 1;
}

/* connection:prepare(sql) -> statement | nil, message, code. Only the first statement of `sql` is prepared. */
static int connection_prepare(lua_State *L) {
  connection *c = check_connection(L, 1);
  size_t len;
  const char *sql = check_cstring(L, 2, &len);
  if (len > INT_MAX) return luaL_error(L, "the SQL text is too long");
  statement *s = (statement *)lua_newuserdatauv(L, sizeof(statement), 1);
  s->stmt = NULL;
  s->db = c->db;
  luaL_setmetatable(L, STATEMENT_METATABLE);
  lua_pushvalue(L, 1);
  lua_setiuservalue(L, -2, 1);
  int rc = sqlite3_prepare_v2(c->db, sql, (int)len, &s->stmt, NULL);
  if (rc != SQLITE_OK) return push_failure(L, c->db, rc);
  if (!s->stmt) return luaL_error(L, "the SQL text holds no statement");
  return 1;
}

static int connection_changes(lua_State *L) {
  lua_pushinteger(L, sqlite3_changes64(check_connection(L, 1)->db));
  return 1;
}

static int connection_last_insert_rowid(lua_State *L) {
  lua_pushinteger(L, sqlite3_last_insert_rowid(check_connection(L, 1)->db));
  return 1;
}

/* connection:busy_timeout(milliseconds): https://sqlite.org/c3ref/busy_timeout.html */
static int connection_busy_timeout(lua_State *L) {
  connection *c = check_connection(L, 1);
  lua_Integer ms = luaL_checkinteger(L, 2);
  luaL_argcheck(L, ms >= 0 && ms <= INT_MAX, 2, "out of range");
  int rc = sqlite3_busy_timeout(c->db, (int)ms);
  if (rc != SQLITE_OK) return push_failure(L, c->db, rc);
  lua_pushboolean(L, 1);
  return 1;
}

static int statement_finalize(lua_State *L) {
  statement *s = (statement *)luaL_checkudata(L, 1, STATEMENT_METATABLE);
  if (s->stmt) {
    sqlite3_finalize(s->stmt);
    s->stmt = NULL;
  }
  return 0;
}

/* The 1-based index of a parameter given by position (integer) or by name (string, with its prefix: ":a", "@a", "$a"). */
static int parameter_index(lua_State *L, statement *s, int arg) {
  if (lua_type(L, arg) == LUA_TSTRING) {
    int index = sqlite3_bind_parameter_index(s->stmt, lua_tostring(L, arg));
    if (index == 0) luaL_error(L, "no parameter named '%s'", lua_tostring(L, arg));
    return index;
  }
  lua_Integer index = luaL_checkinteger(L, arg);
  luaL_argcheck(L, index >= 1 && index <= sqlite3_bind_parameter_count(s->stmt), arg, "parameter index out of range");
  return (int)index;
}

static int bind_result(lua_State *L, statement *s, int rc) {
  if (rc != SQLITE_OK) return push_failure(L, s->db, rc);
  lua_pushboolean(L, 1);
  return 1;
}

/* statement:bind(parameter, value) -> true | nil, message, code */
static int statement_bind(lua_State *L) {
  statement *s = check_statement(L, 1);
  int index = parameter_index(L, s, 2);
  int rc;
  switch (lua_type(L, 3)) {
    case LUA_TNIL:
      rc = sqlite3_bind_null(s->stmt, index);
      break;
    case LUA_TBOOLEAN:
      rc = sqlite3_bind_int(s->stmt, index, lua_toboolean(L, 3));
      break;
    case LUA_TNUMBER:
      if (lua_isinteger(L, 3)) {
        rc = sqlite3_bind_int64(s->stmt, index, (sqlite3_int64)lua_tointeger(L, 3));
      } else {
        rc = sqlite3_bind_double(s->stmt, index, (double)lua_tonumber(L, 3));
      }
      break;
    case LUA_TSTRING: {
      size_t len;
      const char *text = lua_tolstring(L, 3, &len);
      rc = sqlite3_bind_text64(s->stmt, index, text, (sqlite3_uint64)len, SQLITE_TRANSIENT, SQLITE_UTF8);
      break;
    }
    default:
      return luaL_typeerror(L, 3, "nil, boolean, number or string");
  }
  return bind_result(L, s, rc);
}

/* statement:bind_blob(parameter, bytes) -> true | nil, message, code */
static int statement_bind_blob(lua_State *L) {
  statement *s = check_statement(L, 1);
  int index = parameter_index(L, s, 2);
  size_t len;
  const char *bytes = luaL_checklstring(L, 3, &len);
  return bind_result(L, s, sqlite3_bind_blob64(s->stmt, index, bytes, (sqlite3_uint64)len, SQLITE_TRANSIENT));
}

static int statement_bind_parameter_count(lua_State *L) {
  lua_pushinteger(L, sqlite3_bind_parameter_count(check_statement(L, 1)->stmt));
  return 1;
}

static int statement_clear_bindings(lua_State *L) {
  sqlite3_clear_bindings(check_statement(L, 1)->stmt);
  return 0;
}

/* statement:step() -> true (a row is available) | false (done) | nil, message, code */
static int statement_step(lua_State *L) {
  statement *s = check_statement(L, 1);
  int rc = sqlite3_step(s->stmt);
  if (rc == SQLITE_ROW) {
    lua_pushboolean(L, 1);
    return 1;
  }
  if (rc == SQLITE_DONE) {
    lua_pushboolean(L, 0);
    return 1;
  }
  return push_failure(L, s->db, rc);
}

/* statement:reset() -> true | nil, message, code (the code of the last step, if it failed) */
static int statement_reset(lua_State *L) {
  statement *s = check_statement(L, 1);
  int rc = sqlite3_reset(s->stmt);
  if (rc != SQLITE_OK) return push_failure(L, s->db, rc);
  lua_pushboolean(L, 1);
  return 1;
}

static int statement_column_count(lua_State *L) {
  lua_pushinteger(L, sqlite3_column_count(check_statement(L, 1)->stmt));
  return 1;
}

/* The 0-based column index of argument `arg`, checked against the column count. */
static int column_index(lua_State *L, statement *s, int arg) {
  lua_Integer index = luaL_checkinteger(L, arg);
  luaL_argcheck(L, index >= 1 && index <= sqlite3_column_count(s->stmt), arg, "column index out of range");
  return (int)index - 1;
}

/* statement:column_name(i), 1-based */
static int statement_column_name(lua_State *L) {
  statement *s = check_statement(L, 1);
  lua_pushstring(L, sqlite3_column_name(s->stmt, column_index(L, s, 2)));
  return 1;
}

/* statement:column_type(i) -> "null" | "integer" | "float" | "text" | "blob", of the current row, 1-based */
static int statement_column_type(lua_State *L) {
  statement *s = check_statement(L, 1);
  switch (sqlite3_column_type(s->stmt, column_index(L, s, 2))) {
    case SQLITE_INTEGER: lua_pushliteral(L, "integer"); break;
    case SQLITE_FLOAT: lua_pushliteral(L, "float"); break;
    case SQLITE_TEXT: lua_pushliteral(L, "text"); break;
    case SQLITE_BLOB: lua_pushliteral(L, "blob"); break;
    default: lua_pushliteral(L, "null"); break;
  }
  return 1;
}

/* Pushes the value of column `i` (0-based) of the current row; `null` is the stack index of what stands for NULL (0: nil). */
static void push_column(lua_State *L, sqlite3_stmt *stmt, int i, int null) {
  switch (sqlite3_column_type(stmt, i)) {
    case SQLITE_INTEGER:
      lua_pushinteger(L, (lua_Integer)sqlite3_column_int64(stmt, i));
      break;
    case SQLITE_FLOAT:
      lua_pushnumber(L, (lua_Number)sqlite3_column_double(stmt, i));
      break;
    case SQLITE_TEXT: {
      /* The text first, then its size: the order the SQLite documentation requires (c3ref/column_blob.html). */
      const unsigned char *text = sqlite3_column_text(stmt, i);
      if (!text && sqlite3_errcode(sqlite3_db_handle(stmt)) == SQLITE_NOMEM) luaL_error(L, "out of memory in SQLite");
      lua_pushlstring(L, (const char *)text, (size_t)sqlite3_column_bytes(stmt, i));
      break;
    }
    case SQLITE_BLOB: {
      const void *bytes = sqlite3_column_blob(stmt, i);
      if (!bytes && sqlite3_column_bytes(stmt, i) > 0) luaL_error(L, "out of memory in SQLite");
      lua_pushlstring(L, bytes ? (const char *)bytes : "", (size_t)sqlite3_column_bytes(stmt, i));
      break;
    }
    default:
      if (null) lua_pushvalue(L, null);
      else lua_pushnil(L);
      break;
  }
}

/* statement:column(i) -> value of the current row, 1-based (NULL is nil) */
static int statement_column(lua_State *L) {
  statement *s = check_statement(L, 1);
  push_column(L, s->stmt, column_index(L, s, 2), 0);
  return 1;
}

/* statement:tuples(null, max_rows) -> { tuple, ... } | nil, message, code
 * Steps the statement to its end and returns every row as a tuple: a table reachable by position (1-based) and by column
 * name (the last of two columns of the same name wins), as `hecate.sql.ResultSet` wants its `tuples`. NULL is `null` (any
 * value, nil if absent). `max_rows` (an integer, 0 or absent: no limit) bounds the rows kept: one more is an error
 * (SQLITE_TOOBIG), so a result cannot exhaust memory. A step that fails gives its error; the statement is left to be reset by
 * the caller. */
static int statement_tuples(lua_State *L) {
  statement *s = check_statement(L, 1);
  int null = lua_isnoneornil(L, 2) ? 0 : 2;
  lua_Integer limit = luaL_optinteger(L, 3, 0);
  luaL_argcheck(L, limit >= 0, 3, "max_rows must not be negative");
  int count = sqlite3_column_count(s->stmt);
  luaL_checkstack(L, 5, "not enough stack space");
  lua_createtable(L, 0, 0); /* the result, at `result` */
  int result = lua_gettop(L);
  lua_createtable(L, count, 0); /* the column names, 1-based */
  for (int i = 0; i < count; i++) {
    const char *name = sqlite3_column_name(s->stmt, i);
    if (!name) return luaL_error(L, "out of memory in SQLite");
    lua_pushstring(L, name);
    lua_rawseti(L, -2, i + 1);
  }
  int names = result + 1;
  lua_Integer n = 0;
  for (;;) {
    int rc = sqlite3_step(s->stmt);
    if (rc == SQLITE_DONE) {
      lua_settop(L, result);
      return 1;
    }
    if (rc != SQLITE_ROW) {
      lua_settop(L, result - 1);
      return push_failure(L, s->db, rc);
    }
    if (limit > 0 && n >= limit) {
      lua_settop(L, result - 1);
      lua_pushnil(L);
      lua_pushliteral(L, "a result exceeds max_rows");
      lua_pushinteger(L, SQLITE_TOOBIG);
      return 3;
    }
    lua_createtable(L, count, count);
    for (int i = 0; i < count; i++) {
      push_column(L, s->stmt, i, null);
      lua_rawgeti(L, names, i + 1);
      lua_pushvalue(L, -2);
      lua_rawset(L, -4);
      lua_rawseti(L, -2, i + 1);
    }
    lua_rawseti(L, result, ++n);
  }
}

static int native_version(lua_State *L) {
  lua_pushstring(L, sqlite3_libversion());
  lua_pushinteger(L, sqlite3_libversion_number());
  return 2;
}

/* native.threadsafe() -> the compile-time threading mode: 0 single, 1 serialized, 2 multi-thread */
static int native_threadsafe(lua_State *L) {
  lua_pushinteger(L, sqlite3_threadsafe());
  return 1;
}

#if defined(_WIN32)
#define HECATE_EXPORT __declspec(dllexport)
#elif defined(__GNUC__)
#define HECATE_EXPORT __attribute__((visibility("default")))
#else
#define HECATE_EXPORT
#endif

static void make_metatable(lua_State *L, const char *name, const luaL_Reg *methods, const luaL_Reg *meta) {
  if (luaL_newmetatable(L, name)) {
    luaL_setfuncs(L, meta, 0);
    lua_newtable(L);
    luaL_setfuncs(L, methods, 0);
    lua_setfield(L, -2, "__index");
    lua_pushstring(L, name);
    lua_setfield(L, -2, "__metatable");
  }
  lua_pop(L, 1);
}

HECATE_EXPORT int luaopen_hecate_sqlite_native(lua_State *L) {
  static const luaL_Reg connection_methods[] = {{"close", connection_close},
                                                {"exec", connection_exec},
                                                {"prepare", connection_prepare},
                                                {"changes", connection_changes},
                                                {"last_insert_rowid", connection_last_insert_rowid},
                                                {"busy_timeout", connection_busy_timeout},
                                                {NULL, NULL}};
  static const luaL_Reg connection_meta[] = {{"__gc", connection_close}, {"__close", connection_close}, {NULL, NULL}};
  static const luaL_Reg statement_methods[] = {{"finalize", statement_finalize},
                                               {"bind", statement_bind},
                                               {"bind_blob", statement_bind_blob},
                                               {"bind_parameter_count", statement_bind_parameter_count},
                                               {"clear_bindings", statement_clear_bindings},
                                               {"step", statement_step},
                                               {"reset", statement_reset},
                                               {"column_count", statement_column_count},
                                               {"column_name", statement_column_name},
                                               {"column_type", statement_column_type},
                                               {"column", statement_column},
                                               {"tuples", statement_tuples},
                                               {NULL, NULL}};
  static const luaL_Reg statement_meta[] = {{"__gc", statement_finalize}, {"__close", statement_finalize}, {NULL, NULL}};
  static const luaL_Reg functions[] = {{"open", native_open}, {"version", native_version}, {"threadsafe", native_threadsafe}, {NULL, NULL}};
  make_metatable(L, CONNECTION_METATABLE, connection_methods, connection_meta);
  make_metatable(L, STATEMENT_METATABLE, statement_methods, statement_meta);
  luaL_newlib(L, functions);
  static const struct {
    const char *name;
    int value;
  } constants[] = {{"OPEN_READONLY", SQLITE_OPEN_READONLY}, {"OPEN_READWRITE", SQLITE_OPEN_READWRITE},
                   {"OPEN_CREATE", SQLITE_OPEN_CREATE},     {"OPEN_URI", SQLITE_OPEN_URI},
                   {"BUSY", SQLITE_BUSY},                   {"CONSTRAINT", SQLITE_CONSTRAINT},
                   {"CONSTRAINT_UNIQUE", SQLITE_CONSTRAINT_UNIQUE}, {"CONSTRAINT_PRIMARYKEY", SQLITE_CONSTRAINT_PRIMARYKEY},
                   {"CANTOPEN", SQLITE_CANTOPEN}, {NULL, 0}};
  for (int i = 0; constants[i].name; i++) {
    lua_pushinteger(L, constants[i].value);
    lua_setfield(L, -2, constants[i].name);
  }
  return 1;
}
