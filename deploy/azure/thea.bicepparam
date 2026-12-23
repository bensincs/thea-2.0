using './main.bicep'

// Adopted from rg-thea in subscription 5f05718a-d5ee-47cd-a76c-1696d30947ec.
// These are resource/principal identifiers, not credentials.
param name = 'thea-33azanjhohveq'
param location = 'swedencentral'
param tags = {
  app: 'thea-2.0'
}
param principalId = '2266c9a3-1f5c-4387-b6fa-5d3b730345d9'
param principalType = 'User'
param liveModel = 'gpt-live-1.2'
param liveModelVersion = '2026-12-18'
param liveCapacity = 1
param backendModel = 'gpt-6-luna'
param backendModelVersion = '2026-09-22'
param backendCapacity = 100
