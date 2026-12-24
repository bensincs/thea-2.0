---
title: Azure
about: Everything Thea has in Azure, and how to change it.
order: 6
---

`deploy/azure/main.bicep` declares everything Thea has in Azure, and `thea.bicepparam` holds your
own names. Git ignores that file. Change these files, not the portal.

| Resource | What for |
| --- | --- |
| Foundry account | Her voice. Sign-in by identity only; keys are off. |
| `gpt-live-1.2` deployment | Live conversation. Capacity 1 is about one new call a minute. |
| `gpt-6-luna` deployment | Kept from an earlier setup. Her brain uses GitHub Copilot, not this. |
| Two role assignments | Let you use the account |
| Storage account (`backup.bicep`) | [Encrypted backups](server.md#backups), private, kept 30 days |

You need the Azure CLI, signed in. The script stops if it is not.

```sh
az login
cp deploy/azure/example.bicepparam deploy/azure/thea.bicepparam   # then fill in your values
az group create --name rg-thea --location swedencentral           # first time only
bash deploy/azure/deploy.sh validate
bash deploy/azure/deploy.sh what-if      # always read this first
bash deploy/azure/deploy.sh apply        # shows it again and asks
```

`apply` never deletes anything that is not in the files.

It uses the Azure CLI's current subscription and the group `rg-thea`. `THEA_AZURE_SUBSCRIPTION` and
`THEA_AZURE_GROUP` choose others.

## Known difference

For one account made before these files, what-if reports one change nobody asked for: removing
`properties.armFeatures: ["Microsoft.CognitiveServices/Fireworks.EnableDeploy"]`. Azure returns that property but
does not document it as something you can set. Decide about it before applying; it is not assumed harmless.
