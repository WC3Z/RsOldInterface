// Runs read_benchmark.lua against a copy of the plugin: the working tree, or the folder given
// (one with src/ in it), to compare two versions.
//
//   cd tests && npm run benchmark [-- <dir>]
import { LuaFactory } from "wasmoon";
import fs from "fs";
import path from "path";
import { fileURLToPath } from "url";

const testsDir = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(process.argv[2] ?? path.join(testsDir, ".."));

// Without the debug tools, as in a release build.
function luaFiles(dir) {
    return fs.readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
        const file = path.join(dir, entry.name);
        if (entry.isDirectory()) {
            return entry.name === "debug" ? [] : luaFiles(file);
        }
        return entry.name.endsWith(".lua") ? [file] : [];
    });
}

const factory = new LuaFactory();
for (const file of luaFiles(path.join(root, "src"))) {
    await factory.mountFile(path.relative(root, file), fs.readFileSync(file, "utf8"));
}
// In place of the debug tools: switched off, and only noting which step the plugin is at, so
// the benchmark can count each step's reads.
await factory.mountFile("src/debug/events.lua", `
local events = setmetatable({ enabled = false }, { __index = function () return function () end end })
function events.skips(step)
    current_step = step
    return false
end
return events`);

const lua = await factory.createEngine();
console.log(`Reads from the game by the plugin in ${root}`);
try {
    await lua.doString(fs.readFileSync(path.join(testsDir, "read_benchmark.lua"), "utf8"));
} catch (error) {
    console.log(`FAILED: ${error.message}`);
    process.exitCode = 1;
} finally {
    lua.global.close();
}
