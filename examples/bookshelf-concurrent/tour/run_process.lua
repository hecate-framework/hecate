-- Run a program to completion and capture what it writes. Run it from the
-- project directory: `hecate run tour/run_process.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local reactor = require("hecate.reactor")

-- The program is the Lua interpreter that runs this file (`arg[-1]`), so that
-- the script needs nothing installed. Yours is the program you want to run.
local LUA = arg[-1]

reactor.run(function()
  -- A program that runs to completion: its output is captured.
  local export = reactor.run_process(LUA, {
    "-e", "print('9780441172719,Dune'); io.stderr:write('1 book\\n'); os.exit(0)",
  })
  print(export.code, export.signal)
  -- Prints: 0	0

  -- (Windows ends its lines with "\r\n": strip both.)
  print(("stdout: %s | stderr: %s"):format(export.stdout:gsub("\r?\n$", ""), export.stderr:gsub("\r?\n$", "")))
  -- Prints: stdout: 9780441172719,Dune | stderr: 1 book

  -- A program that exits with an error code is not an error of the call: the
  -- code is in the result.
  local failed = reactor.run_process(LUA, { "-e", "os.exit(3)" })
  print(failed.code)
  -- Prints: 3

  -- A program that cannot be started raises.
  local ok, err = pcall(reactor.run_process, "no-such-program-on-this-machine")
  print(ok, core.name(err))
  -- Prints: false	IoError
end)
