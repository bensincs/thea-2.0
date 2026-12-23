# Azure

`deploy/azure/main.bicep` declares everything Thea has in Azure, and `thea.bicepparam` holds this
deployment's names. Change those files, not the portal.

| Resource | What for |
| --- | --- |
| Foundry account | Her voice. Sign-in by identity only; keys are off. |
| `gpt-live-1.2` deployment | Live conversation. Capacity 1 is about one new call a minute. |
| `gpt-6-luna` deployment | Kept from an earlier setup. Her brain uses GitHub Copilot, not this. |
| Two role assignments | Let you use the account |
| Storage account (`backup.bicep`) | [Encrypted backups](setup.md#backups), private, kept 30 days |

```sh
bash deploy/azure/deploy.sh validate
bash deploy/azure/deploy.sh what-if      # always read this first
bash deploy/azure/deploy.sh apply        # shows it again and asks
```

`apply` never deletes anything that is not in the files.

**To host your own,** put your own names and principal ID in `thea.bicepparam`, and your subscription in
`deploy.sh`.

## Known difference

For the existing account, what-if reports one change nobody asked for: removing
`properties.armFeatures: ["Microsoft.CognitiveServices/Fireworks.EnableDeploy"]`. Azure returns that property but
does not document it as something you can set. Decide about it before applying; it is not assumed harmless.
