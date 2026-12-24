// What `thea configure azure` creates for a new owner: one Foundry resource, one voice model, and their access to it.
targetScope = 'resourceGroup'

@minLength(2)
@maxLength(64)
param name string
param location string
@description('The person who will be signed in on Thea\'s server.')
param principalId string
param liveModel string = 'gpt-live-1.2'
param liveModelVersion string = '2026-12-18'

resource foundry 'Microsoft.CognitiveServices/accounts@2025-06-01' = {
  name: name
  location: location
  tags: { app: 'thea' }
  kind: 'AIServices'
  sku: { name: 'S0' }
  properties: {
    customSubDomainName: name
    allowProjectManagement: false
    disableLocalAuth: true
    publicNetworkAccess: 'Enabled'
  }
}

resource live 'Microsoft.CognitiveServices/accounts/deployments@2025-06-01' = {
  parent: foundry
  name: liveModel
  sku: { name: 'GlobalStandard', capacity: 1 }
  properties: {
    model: { format: 'OpenAI', name: liveModel, version: liveModelVersion }
    versionUpgradeOption: 'OnceNewDefaultVersionAvailable'
  }
}

// Cognitive Services OpenAI User, and Cognitive Services User.
resource access 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for role in ['5e0bd9bd-7b93-4f28-af87-19fc36ad61bd', 'a97b65f3-24c7-4388-baec-2e87135dc908']: {
  name: guid(foundry.id, principalId, role)
  scope: foundry
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', role)
    principalId: principalId
    principalType: 'User'
  }
}]

output deployment string = live.name
