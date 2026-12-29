-- db-multiple server: `GET /queries?queries=20`: 20 rows read one by one, by key (benchmarks/lib/db_server.lua).
-- Usage: lua benchmarks/scenarios/db-multiple/server.lua [port] [orm|driver]   (from the repository root; 0 = a free port)
global <const> dofile
dofile("benchmarks/lib/db_server.lua")("multiple")
