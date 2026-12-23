import { AzureCliCredential, DefaultAzureCredential, ManagedIdentityCredential } from "@azure/identity";

export function azureCredential(mode = process.env.THEA_AZURE_CREDENTIAL || "default") {
  switch (mode) {
    case "azure-cli": return new AzureCliCredential();
    case "managed-identity": return new ManagedIdentityCredential();
    case "default": return new DefaultAzureCredential();
    default: throw new Error("THEA_AZURE_CREDENTIAL must be default, azure-cli or managed-identity.");
  }
}
