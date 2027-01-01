-- db-updates server: `GET /updates?queries=20`: 20 rows read by key, changed and written in one transaction (benchmarks/lib/db_server.lua).
-- Usage: lua benchmarks/scenarios/db-updates/server.lua [port] [orm|driver]   (from the repository root; 0 = a free port)
global <const> dofile
dofile("benchmarks/lib/db_server.lua")("updates")
