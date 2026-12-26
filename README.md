# rocked

Everything about LuaRocks which [lde](https://lde.sh) needs: reads rockspecs and the lists of luarocks.org, and runs
build and test backends.

## Rockspecs

A rockspec is a Lua program. It runs in a Lua state of its own, without files, processes or the FFI,
and is stopped if it takes too long.

```lua
local rocked = require("rocked")

local ok, spec = rocked.parse(text)
if ok then print(spec.package, spec.version) end
```

What a backend prints as an error goes to `onMessage` of the options. rocked itself prints nothing.

## What is on luarocks.org

`rocked.manifest` reads its list of rocks and picks versions from it. It downloads nothing: you hand it the text of
`https://luarocks.org/manifest-5.1`.

```lua
local manifests = require("rocked.manifest")

local manifest = manifests.Manifest.new(text)
local best = manifests.listBest(manifest, "lpeg", ">= 1.0")[1]
print(best.version, best.rockspecUrl, best.srcUrl)
```
