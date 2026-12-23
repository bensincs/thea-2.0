import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtemp, mkdir, writeFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { DefaultResourceLoader } from "@earendil-works/pi-coding-agent";
import { Type } from "typebox";

test("SDK skips global/project extensions while retaining instructions, skills and inline tools", async () => {
  const dir = await mkdtemp(join(tmpdir(), "thea-resources-"));
  const cwd = join(dir, "repo");
  const agentDir = join(dir, "agent");
  let inlineLoaded = false;
  try {
    for (const path of [join(cwd, ".pi/extensions"), join(cwd, ".pi/skills/probe"), join(agentDir, "extensions")])
      await mkdir(path, { recursive: true });
    await writeFile(join(cwd, "AGENTS.md"), "# Project probe instructions\n");
    await writeFile(join(agentDir, "AGENTS.md"), "# Global probe instructions\n");
    await writeFile(join(cwd, ".pi/skills/probe/SKILL.md"), "---\nname: probe\ndescription: Resource probe\n---\n# Probe\n");
    const bad = 'throw new Error("Discovered extension must never execute"); export default () => {};';
    await writeFile(join(cwd, ".pi/extensions/bad.ts"), bad);
    await writeFile(join(agentDir, "extensions/bad.ts"), bad);
    const loader = new DefaultResourceLoader({
      cwd, agentDir, noExtensions: true,
      extensionFactories: [pi => {
        inlineLoaded = true;
        pi.registerTool({
          name: "probe_inline", label: "Probe", description: "Probe", parameters: Type.Object({}),
          async execute() { return { content: [{ type: "text", text: "ok" }], details: {} }; },
        });
      }],
    });
    await loader.reload();
    assert.equal(inlineLoaded, true);
    assert.deepEqual(loader.getExtensions().errors, []);
    assert.equal(loader.getExtensions().extensions.length, 1);
    assert.ok(loader.getExtensions().extensions.every(e => e.path.startsWith("<inline:")));
    const instructions = loader.getAgentsFiles().agentsFiles.map(f => f.path);
    assert.ok(instructions.includes(join(cwd, "AGENTS.md")));
    assert.ok(instructions.includes(join(agentDir, "AGENTS.md")));
    assert.ok(loader.getSkills().skills.some(s => s.name === "probe"));
  } finally { await rm(dir, { recursive: true, force: true }); }
});
