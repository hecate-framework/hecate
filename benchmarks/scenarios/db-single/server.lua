-- db-single server: `GET /db`: one row read by its key (benchmarks/lib/db_server.lua).
-- Usage: lua benchmarks/scenarios/db-single/server.lua [port] [orm|driver]   (from the repository root; 0 = a free port)
global <const> dofile
dofile("benchmarks/lib/db_server.lua")("single")
