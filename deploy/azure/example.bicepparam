using './main.bicep'

// Copy this to thea.bicepparam, which Git ignores, and fill in your own values.
// The name must be free across all of Azure: it becomes https://NAME.openai.azure.com
param name = 'thea-CHANGE-ME'
param location = 'swedencentral'
param tags = {
  app: 'thea-2.0'
}
// You: az ad signed-in-user show --query id --output tsv
param principalId = '00000000-0000-0000-0000-000000000000'
param principalType = 'User'
param liveModel = 'gpt-live-1.2'
param liveModelVersion = '2026-12-18'
param liveCapacity = 1
param backendModel = 'gpt-6-luna'
param backendModelVersion = '2026-09-22'
param backendCapacity = 100
