import { test } from "node:test";
import assert from "node:assert/strict";
import { FIXED_REPLY } from "./index.js";
test("the phase-one response never pretends that Pi is connected", () => assert.match(FIXED_REPLY, /Pi is not connected/));
