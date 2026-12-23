import { test } from "node:test";
import assert from "node:assert/strict";
import { azureCredential } from "./azure.js";

test("Azure credential source is explicit and unsupported modes never fall back", () => {
  assert.equal(azureCredential("azure-cli").constructor.name, "AzureCliCredential");
  assert.equal(azureCredential("managed-identity").constructor.name, "ManagedIdentityCredential");
  assert.equal(azureCredential("default").constructor.name, "DefaultAzureCredential");
  assert.throws(() => azureCredential("unknown"), /THEA_AZURE_CREDENTIAL/);
});
