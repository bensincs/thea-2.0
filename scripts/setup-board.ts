import {resolve} from "node:path";
import {initializeBoard} from "@thea/vikunja";
if(!process.argv.includes("--run"))throw new Error("--run creates a new persistent loopback Vikunja board; it never reconfigures an existing service.");
await initializeBoard({binary:resolve(".local/tools/vikunja"),dir:resolve(".local/vikunja"),port:3456,proxyPort:3457,hookTarget:"http://127.0.0.1:4310/hooks/vikunja"});
console.log("Board initialized. Config and limited 90-day API token are private under .local/vikunja/. Start Vikunja with --config .local/vikunja/config.yml web.");
