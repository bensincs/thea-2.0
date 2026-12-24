---
title: Azure
about: What Thea creates in your Azure subscription, and what it costs.
order: 5
---

Thea uses your own Azure subscription. Install the [Azure CLI](https://aka.ms/install-azure-cli), sign in, and she does the rest:

```sh
az login
thea configure azure          # her voice
thea configure backups        # storage for nightly backups, if you want them
```

She uses whichever subscription the Azure CLI has chosen; `az account set` changes it. Before anything is created,
Azure lists exactly what will change and asks you.

| Command | What it creates, in the resource group `rg-thea` |
| --- | --- |
| `thea configure azure` | A Microsoft Foundry resource, with a `gpt-live-1.2` model that allows about one new call a minute |
| | Permission for you to use it. Sign-in is by identity only: there are no keys to leak. |
| `thea configure backups` | A private storage account that deletes backups after 30 days, and permission for you to write to it |

You need to be allowed to create resources and give permissions there, as an **Owner** is. If you already have a
`gpt-live` model, `thea configure azure` offers that instead, and creates nothing.

## What it costs

Azure charges for calls by use, and a little for stored backups. A Foundry resource nobody calls costs nothing. See Azure's own
[prices](https://azure.microsoft.com/pricing/details/cognitive-services/openai-service/).

## Taking it away

`thea uninstall` leaves Azure alone. To delete everything above, **including your backups**:

```sh
az group delete --name rg-thea
```

Check first that nothing else of yours is in that group.
