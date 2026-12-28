/* Proof of concept (OQ-193), not production code: libpq behind a small Lua C module that yields the values Hecate uses.
   Non-blocking use: send, wait on the socket in the Lua reactor, consume, then collect. */
#include <stdlib.h>
#include <string.h>
#include <libpq-fe.h>
#include <lua.h>
#include <lauxlib.h>

typedef struct { PGconn *pg; } Conn;

static PGconn *check(lua_State *L) { return ((Conn *)luaL_checkudata(L, 1, "poc.conn"))->pg; }
static int fail(lua_State *L, PGconn *pg) { return luaL_error(L, "libpq: %s", PQerrorMessage(pg)); }

static int l_connect(lua_State *L) {
  Conn *c = lua_newuserdatauv(L, sizeof *c, 0);
  c->pg = PQconnectdb(luaL_checkstring(L, 1));
  luaL_setmetatable(L, "poc.conn");
  if (PQstatus(c->pg) != CONNECTION_OK) return fail(L, c->pg);
  return 1;
}
static int l_gc(lua_State *L) {
  Conn *c = luaL_checkudata(L, 1, "poc.conn");
  if (c->pg) { PQfinish(c->pg); c->pg = NULL; }
  return 0;
}
static int l_socket(lua_State *L) { lua_pushinteger(L, PQsocket(check(L))); return 1; }
static int l_send(lua_State *L) {
  PGconn *pg = check(L);
  if (!PQsendQuery(pg, luaL_checkstring(L, 2))) return fail(L, pg);
  return 0;
}
static int l_prepare(lua_State *L) {
  PGconn *pg = check(L);
  PGresult *r = PQprepare(pg, luaL_checkstring(L, 2), luaL_checkstring(L, 3), 0, NULL);
  int ok = PQresultStatus(r) == PGRES_COMMAND_OK;
  PQclear(r);
  if (!ok) return fail(L, pg);
  return 0;
}
static int l_send_prepared(lua_State *L) {
  PGconn *pg = check(L);
  const char *values[1] = { luaL_checkstring(L, 3) };
  if (!PQsendQueryPrepared(pg, luaL_checkstring(L, 2), 1, values, NULL, NULL, 0)) return fail(L, pg);
  return 0;
}
/* true when a result can be read without blocking */
static int l_ready(lua_State *L) {
  PGconn *pg = check(L);
  if (!PQconsumeInput(pg)) return fail(L, pg);
  lua_pushboolean(L, !PQisBusy(pg));
  return 1;
}

/* collect(conn, null, decoder_of(oid)) -> names, oids, rows */
static int l_collect(lua_State *L) {
  PGconn *pg = check(L);
  luaL_checkany(L, 2);
  luaL_checktype(L, 3, LUA_TFUNCTION);
  lua_settop(L, 3);
  PGresult *r = PQgetResult(pg);
  if (!r || (PQresultStatus(r) != PGRES_TUPLES_OK && PQresultStatus(r) != PGRES_COMMAND_OK)) { PQclear(r); return fail(L, pg); }
  int n = PQntuples(r), w = PQnfields(r);
  luaL_checkstack(L, w + 16, "too many columns");
  lua_createtable(L, w, 0);                                   /* 4 names */
  lua_createtable(L, w, 0);                                   /* 5 oids */
  Oid *oid = lua_newuserdatauv(L, (w + 1) * sizeof *oid, 0);  /* 6 */
  lua_createtable(L, w, 0);                                   /* 7 decoders of the other types */
  for (int i = 0; i < w; i++) {
    oid[i] = PQftype(r, i);
    lua_pushstring(L, PQfname(r, i)); lua_rawseti(L, 4, i + 1);
    lua_pushinteger(L, oid[i]); lua_rawseti(L, 5, i + 1);
    lua_pushvalue(L, 3); lua_pushinteger(L, oid[i]); lua_call(L, 1, 1); lua_rawseti(L, 7, i + 1);
  }
  lua_createtable(L, n, 0);                                   /* 8 rows */
  for (int t = 0; t < n; t++) {
    lua_createtable(L, w, 0);
    for (int i = 0; i < w; i++) {
      if (PQgetisnull(r, t, i)) { lua_pushvalue(L, 2); }
      else {
        const char *v = PQgetvalue(r, t, i);
        int len = PQgetlength(r, t, i);
        switch (oid[i]) {
          case 20: case 21: case 23: case 26: lua_pushinteger(L, strtoll(v, NULL, 10)); break;
          case 700: case 701: lua_pushnumber(L, strtod(v, NULL)); break;
          case 16: lua_pushboolean(L, v[0] == 't'); break;
          case 18: case 19: case 25: case 114: case 1042: case 1043: case 3802: lua_pushlstring(L, v, len); break;
          default:
            lua_rawgeti(L, 7, i + 1);
            lua_pushlstring(L, v, len); lua_pushinteger(L, 1); lua_pushinteger(L, len);
            lua_call(L, 3, 1);
        }
      }
      lua_rawseti(L, -2, i + 1);
    }
    lua_rawseti(L, 8, t + 1);
  }
  PQclear(r);
  while ((r = PQgetResult(pg)) != NULL) PQclear(r);
  lua_pushvalue(L, 4); lua_pushvalue(L, 5); lua_pushvalue(L, 8);
  return 3;
}

/* The approach of pdo_pgsql: the finished tuples are built in C, each reachable by position and by name, with the column name
   strings created once. collect_tuples(conn, null, decoder_of(oid) -> function|false) -> names, oids, tuples
   A decoder of `false` leaves the value as the text of the server (what PDO hands to PHP for dates and decimals). */
static int l_collect_tuples(lua_State *L) {
  PGconn *pg = check(L);
  luaL_checktype(L, 3, LUA_TFUNCTION);
  lua_settop(L, 3);
  PGresult *r = PQgetResult(pg);
  if (!r || PQresultStatus(r) != PGRES_TUPLES_OK) { PQclear(r); return fail(L, pg); }
  int n = PQntuples(r), w = PQnfields(r);
  luaL_checkstack(L, 2 * w + 16, "too many columns");
  lua_createtable(L, w, 0);                                   /* 4 names */
  lua_createtable(L, w, 0);                                   /* 5 oids */
  Oid *oid = lua_newuserdatauv(L, (w + 1) * sizeof *oid, 0);  /* 6 */
  for (int i = 0; i < w; i++) {                               /* 7.. : name i at 7 + 2i, decoder at 8 + 2i */
    oid[i] = PQftype(r, i);
    lua_pushinteger(L, oid[i]); lua_rawseti(L, 5, i + 1);
  }
  for (int i = 0; i < w; i++) {
    lua_pushstring(L, PQfname(r, i));
    lua_pushvalue(L, -1); lua_rawseti(L, 4, i + 1);
    lua_pushvalue(L, 3); lua_pushinteger(L, oid[i]); lua_call(L, 1, 1);
  }
  lua_createtable(L, n, 0);
  int rows = lua_gettop(L);
  for (int t = 0; t < n; t++) {
    lua_createtable(L, w, w);
    for (int i = 0; i < w; i++) {
      if (PQgetisnull(r, t, i)) { lua_pushvalue(L, 2); }
      else {
        const char *v = PQgetvalue(r, t, i);
        int len = PQgetlength(r, t, i);
        switch (oid[i]) {
          case 20: case 21: case 23: case 26: lua_pushinteger(L, strtoll(v, NULL, 10)); break;
          case 700: case 701: lua_pushnumber(L, strtod(v, NULL)); break;
          case 16: lua_pushboolean(L, v[0] == 't'); break;
          default:
            if (lua_toboolean(L, 8 + 2 * i)) {
              lua_pushvalue(L, 8 + 2 * i);
              lua_pushlstring(L, v, len); lua_pushinteger(L, 1); lua_pushinteger(L, len);
              lua_call(L, 3, 1);
            } else lua_pushlstring(L, v, len);
        }
      }
      lua_pushvalue(L, 7 + 2 * i);
      lua_pushvalue(L, -2);
      lua_rawset(L, -4);
      lua_rawseti(L, -2, i + 1);
    }
    lua_rawseti(L, rows, t + 1);
  }
  PQclear(r);
  while ((r = PQgetResult(pg)) != NULL) PQclear(r);
  lua_pushvalue(L, 4); lua_pushvalue(L, 5); lua_pushvalue(L, rows);
  return 3;
}

int luaopen_libpq_poc(lua_State *L) {
  static const luaL_Reg methods[] = { {"socket", l_socket}, {"send", l_send}, {"prepare", l_prepare},
    {"send_prepared", l_send_prepared}, {"ready", l_ready}, {"collect", l_collect}, {"collect_tuples", l_collect_tuples}, {NULL, NULL} };
  static const luaL_Reg functions[] = { {"connect", l_connect}, {NULL, NULL} };
  luaL_newmetatable(L, "poc.conn");
  lua_pushcfunction(L, l_gc); lua_setfield(L, -2, "__gc");
  luaL_newlib(L, methods); lua_setfield(L, -2, "__index");
  luaL_newlib(L, functions);
  return 1;
}
