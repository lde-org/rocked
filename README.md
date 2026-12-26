# rocked

Reads rockspecs, and runs the build and test backends of LuaRocks, for [lde](https://lde.sh).

A rockspec is a Lua program. It runs in a Lua state of its own, without files, processes or the FFI,
and is stopped if it takes too long.

```lua
local rocked = require("rocked")

local ok, spec = rocked.parse(text)
if ok then print(spec.package, spec.version) end
```

What a backend prints as an error goes to `onMessage` of the options. rocked itself prints nothing.
