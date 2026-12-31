-- The other side of later.lua: makes the calls it's given, one after the other, and answers when
-- each is done. It runs as `rex do main.lua script=helper [session=ID]`, and reads JSON lines:
--
--   { id =, how = "call" or "invoke", what =, args = }   answered with { id =, result =, error =, took = }
--   { how = "will", what =, args = }                     a call to make once its input ends

local M = {}

function M.run(args)
  if args.session then rex.call("session.attach", { session_id = args.session }) end
  local clock = (rex.time or {}).monotonic or os.time
  local will
  for line in io.lines() do
    local ask = rex.json.decode(line) or {}
    if ask.how == "will" then
      will = ask.what and ask or nil
    else
      local began = clock()
      local fine, r, err = pcall(ask.how == "call" and rex.call or rex.invoke, ask.what, ask.args)
      if not fine then r, err = nil, r end
      if r == nil then err = tostring(err or "no answer") end
      local answer = { id = ask.id, result = r, error = err and tostring(err) or nil, took = clock() - began }
      io.write(rex.json.encode(answer), "\n")
      io.flush()
    end
  end
  if will then pcall(rex.call, will.what, will.args) end
end

return M
