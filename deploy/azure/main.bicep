targetScope = 'resourceGroup'

@description('Existing Foundry account name and Entra-compatible custom subdomain. Do not rename during adoption.')
@minLength(2)
@maxLength(64)
param name string

@description('Preserve the deployed region during adoption.')
param location string = resourceGroup().location

param tags object

@description('Existing principal with access to the Foundry account. This is not a new grant.')
param principalId string

@allowed([
  'User'
  'Group'
  'ServicePrincipal'
])
param principalType string = 'User'

param liveModel string
param liveModelVersion string

@minValue(1)
param liveCapacity int

param backendModel string
param backendModelVersion string

@minValue(1)
param backendCapacity int

var openAiUser = '5e0bd9bd-7b93-4f28-af87-19fc36ad61bd'
var cognitiveServicesUser = 'a97b65f3-24c7-4388-baec-2e87135dc908'

// These are managed resources, not "existing" references. Deploy in Incremental mode.
resource foundry 'Microsoft.CognitiveServices/accounts@2025-06-01' = {
  name: name
  location: location
  tags: tags
  kind: 'AIServices'
  sku: {
    name: 'S0'
  }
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
  sku: {
    name: 'GlobalStandard'
    capacity: liveCapacity
  }
  properties: {
    currentCapacity: liveCapacity
    model: {
      format: 'OpenAI'
      name: liveModel
      version: liveModelVersion
    }
    raiPolicyName: 'Microsoft.DefaultV2'
    versionUpgradeOption: 'OnceNewDefaultVersionAvailable'
  }
}

resource backend 'Microsoft.CognitiveServices/accounts/deployments@2025-06-01' = {
  parent: foundry
  name: backendModel
  sku: {
    name: 'GlobalStandard'
    capacity: backendCapacity
  }
  properties: {
    currentCapacity: backendCapacity
    model: {
      format: 'OpenAI'
      name: backendModel
      version: backendModelVersion
    }
    raiPolicyName: 'Microsoft.DefaultV2'
    versionUpgradeOption: 'OnceNewDefaultVersionAvailable'
  }
  // Cognitive Services deployments on one account must be updated serially.
  dependsOn: [
    live
  ]
}

// Keep the original deployment's GUID formula: adoption must not duplicate grants.
resource openAiAccess 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(foundry.id, principalId, openAiUser)
  scope: foundry
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', openAiUser)
    principalId: principalId
    principalType: principalType
  }
}

resource cognitiveServicesAccess 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(foundry.id, principalId, cognitiveServicesUser)
  scope: foundry
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', cognitiveServicesUser)
    principalId: principalId
    principalType: principalType
  }
}

@description('Encrypted nightly backups.')
module backup 'backup.bicep' = {
  name: 'thea-backup'
  params: {
    location: location
    tags: tags
    principalId: principalId
    principalType: principalType
  }
}

output backupAccount string = backup.outputs.account
output accountName string = foundry.name
output accountId string = foundry.id
output openAiEndpoint string = 'https://${foundry.name}.openai.azure.com/'
output liveDeployment string = live.name
output backendDeployment string = backend.name
