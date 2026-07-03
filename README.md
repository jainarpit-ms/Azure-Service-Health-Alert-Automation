# Azure Service Health Alert Automation

## What does this do?

Imagine you're running several Azure services (like databases, Kubernetes clusters, web apps, etc.) for your company. Sometimes Azure has problems — an outage, planned maintenance, or a health advisory. When that happens, the right person on your team needs to know **immediately**.

Without this solution, someone has to manually check who owns each service and send them an email. That's slow and error-prone.

**This project automates that entire process.** When Azure detects a problem with a service, it:

1. Catches the alert automatically (via a webhook — basically a URL Azure calls when something happens).
2. Passes the alert to an **AI agent** (powered by GPT-4o) living inside a Logic App.
3. The AI figures out *which* service is affected, then looks up its owner from a simple spreadsheet (CSV file) stored in Azure.
4. Sends a nicely formatted email to the right owner.
5. If something goes wrong at any step, it emails a fallback admin group instead.

> **What's a Logic App?** Think of it like an automated workflow in the cloud — similar to a recipe: "when X happens, do Y, then Z."

---

## How it all fits together

Here's a simple diagram of the flow:

```
Azure notices a problem with a service
        │
        ▼
  Activity Log Alert          ← watches for any "ServiceHealth" event
        │
        │  fires
        ▼
    Action Group              ← a messenger that calls the Logic App
        │
        │  sends the alert details
        ▼
    Logic App (AI Agent)
        │
        ├─ Step 1: Read and validate the alert
        ├─ Step 2: Figure out which service is affected
        ├─ Step 3: Look up the owner's email from the CSV file
        └─ Step 4: Send the owner an email
                      │
                      └─ If no owner found → email the default admin group
                      └─ If something breaks → email the default admin group
```

### What gets created in Azure?

When you deploy this, 5 resources are created in your Azure subscription:

| What it's called | What it is | What it does |
|---|---|---|
| `la-service-health-handler-AIAgent` | Logic App | The brain — runs the AI agent that routes alerts |
| `office365-1` | API Connection | Lets the Logic App send emails via Office 365 |
| `azureblob` | API Connection | Lets the Logic App read the owners CSV from storage |
| `ag-service-health` | Action Group | The middleman that calls the Logic App when an alert fires |
| `alert-service-health` | Activity Log Alert | Watches for Service Health events and triggers the Action Group |

---

## Before you start — what you'll need

Make sure you have these things ready:

| What you need | How to check / where to get it |
|---|---|
| **Azure CLI** (version 2.50 or newer) | Run `az --version` in your terminal. [Install it here](https://learn.microsoft.com/cli/azure/install-azure-cli) if missing. |
| **An Azure subscription** | You need at least "Contributor" access to create resources. |
| **An Office 365 account** | This is the email address that will send the alert notifications. |
| **An Azure Storage account** | Already needs to exist — this is where you'll upload the CSV file. |
| **The service owners CSV file** | A spreadsheet that maps service names to email addresses (see format below). |

### The service owners CSV — what should it look like?

Create a file called `ServicesOwners.csv` and upload it to your storage account (default location: `/demo/ServicesOwners.csv`). It should look like this:

```csv
ServiceName,OwnerEmail
Azure Kubernetes Service,aks-team@contoso.com
Azure SQL,sql-admins@contoso.com
Azure App Service,appservice-ops@contoso.com
```

- The **ServiceName** column must match the service name that Azure uses in its alerts.
- The **OwnerEmail** is whoever should get notified when that service has an issue.

> **This repo assumes the owners list lives in Azure Blob Storage.** That's the simplest setup and works well for most teams. However, the `Service_Owners_Tools` action in the Logic App is just a Blob read — you can swap it out for any other data source that suits your organisation:
>
> | Alternative source | What you'd change |
> |---|---|
> | **SharePoint list or file** | Replace the Blob action with a SharePoint connector action |
> | **Azure File Share (SMB)** | Use the File connector instead of the Blob connector |
> | **Logic App parameters** | Hard-code a small owner map directly in the ARM template parameters (good for a handful of services) |
> | **HTTP API / database** | Call an internal REST endpoint or SQL query that returns the owner for a given service name |
>
> The AI agent doesn't care *how* the data arrives — it just reads whatever text the tool returns. So as long as the replacement action gives back a list of service-to-owner mappings, the rest of the workflow stays the same.

The AI agent reads this file and figures out who to email based on which service is affected.

---

## Deploying — step by step

### Step 1: Get the files

```powershell
git clone https://github.com/<your-org>/Azure-Service-Health-Alert-Automation.git
cd Azure-Service-Health-Alert-Automation
```

### Step 2: Log in to Azure

```powershell
az login
```

A browser window will open. Sign in with your Azure account.

### Step 3: Run the deployment script

```powershell
.\deploy.ps1 `
    -SubscriptionId    "<your-subscription-id>" `
    -ResourceGroupName "rg-service-health" `
    -Location          "eastus" `
    -StorageAccountName "<storage-account-name>" `
    -StorageAccountKey  "<storage-account-key>" `
    -CloudAdminEmail    "cloud-admins@contoso.com"
```

> **Where do I find my Subscription ID?**
> Go to the [Azure portal](https://portal.azure.com), search for "Subscriptions", and copy the ID.

The script does 4 things automatically:
1. Creates the resource group `rg-service-health` if it doesn't already exist.
2. Runs a **dry-run** (called "what-if") so you can see what will be created before anything actually happens.
3. Deploys all 5 resources.
4. Prints a summary with all the resource IDs when done.

#### Extra options

| Option | Required? | Default value | What it changes |
|---|---|---|---|
| `-CloudAdminEmail` | **Yes** | *(none)* | Email or distribution list for failure notifications |
| `-ServiceOwnersBlobPath` | No | `/demo/ServicesOwners.csv` | Where the CSV lives in your storage account |
| `-LogicAppName` | No | `la-service-health-handler-AIAgent` | The name of the Logic App |
| `-ActionGroupName` | No | `ag-service-health` | The name of the Action Group |
| `-AlertName` | No | `alert-service-health` | The name of the Activity Log Alert |
| `-DeploymentName` | No | `ServiceHealthAlert-<timestamp>` | The name of this deployment run |

> **Don't want to put the storage key in the command?** Leave `-StorageAccountKey` out entirely. The storage connection will be created but you'll need to manually authorize it in the Azure portal afterwards (see below).

### Step 4: Authorize the API connections

Two API connections need to be authorized after deployment. Both steps are done in the Azure portal under **API connections**.

#### Office 365 (required — always)

Azure creates the connection but needs you to sign in before it can send emails:

1. Open the [Azure portal](https://portal.azure.com).
2. Search for **API connections**.
3. Click on **office365-1**.
4. Click **Edit API connection**.
5. Click **Authorize** and sign in with the account that should send emails.
6. Click **Save**.

#### Azure Blob Storage (required only if you skipped `-StorageAccountKey`)

If you left `-StorageAccountKey` out during deployment, the Blob connection was created but has no credentials. You must provide them before the Logic App can read the service owners CSV:

1. In **API connections**, click on **azureblob**.
2. Click **Edit API connection**.
3. Enter your **Storage Account Name** and **Access Key**.
4. Click **Save**.

> **Tip:** You can find the access key in the Azure portal under your storage account → **Security + networking** → **Access keys**.

Both of these steps only need to be done once.

---

## How the AI agent actually works

Inside the Logic App there's a single step called `Service_Alert_Routing_Agent`. It uses GPT-4o (OpenAI's model) and works like this:

Think of it like giving an assistant three instructions:

```
You are an AI assistant that handles Azure service alerts.
First, check that the incoming message is actually a real Azure alert.
If it's not, send a failure notification and stop.

Next, figure out which Azure service is having the problem.

Then, find that service's owner email and send them an alert email.
If you can't find an owner, use the default admin email.
```

The agent then decides on its own which actions to take and in what order. It has 4 "tools" available:

> **Want to change what the agent does?** The system prompt and user instructions above are just a starting point. You can rewrite them in `ServiceHealthAlert.json` to change the agent's behaviour — for example, to add priority levels, send Teams messages instead of emails, log incidents to a ticketing system, or include more context in the email body. See the [Customising the solution](#customising-the-solution) section below.

| Tool | What it does |
|---|---|
| `Trigger_input_Read_tool` | Reads the raw alert that came in |
| `Service_Owners_Tools` | Fetches the CSV file from Azure Blob Storage |
| `Send_email_tool` | Sends the HTML alert email via Office 365 |
| `Send_Failure_Notification_Tool` | Sends an error email if something goes wrong |

If the agent doesn't finish within its loop limit (100 iterations), the Logic App automatically sends a fallback failure email to the admin group.

---

## Customizing the solution

### Update the AI agent's instructions (system prompt)

The agent's behaviour is driven entirely by its **system prompt** and **user messages**. You can find and edit them in `ServiceHealthAlert.json` — search for `"role": "system"` and `"role": "user"`.

Here are some examples of what you could change:

| What you want | How to change the prompt |
|---|---|
| Add priority levels (P1 / P2 / P3) | Tell the agent to classify severity based on incident type and include it in the email subject |
| Send a Teams message instead of (or alongside) an email | Add a Teams connector tool and instruct the agent to call it |
| Log the alert to a ticketing system (e.g. ServiceNow, Jira) | Add an HTTP tool that posts to your ticketing API and instruct the agent to create a ticket first |
| Include a remediation runbook link in the email | Tell the agent to look up the runbook URL from a second CSV or a hardcoded mapping |
| Filter out certain event types | Tell the agent to ignore advisory events and only act on incidents and maintenance |

The agent is flexible — it will follow whatever instructions you give it, as long as it has the right tools available. Adding a new tool means adding a new entry under the `tools` block in the Logic App definition.

### Change who gets the fallback "something went wrong" email

This is now a deployment parameter — no need to edit the ARM template. Just pass the address when you deploy:

```powershell
.\deploy.ps1 ... -CloudAdminEmail "your-team@contoso.com"
```

The value is stored as the `cloudAdminEmail` ARM parameter and wired into both failure email actions automatically.

### Switch to a different AI model

Find this line in `ServiceHealthAlert.json`:

```json
"modelId": "gpt-4o"
```

Change `gpt-4o` to whichever model you have deployed in your Azure OpenAI resource.

### Make the AI "think harder" (or faster)

```json
"agentChatCompletionSettings": {
  "reasoningEffort": "medium"
}
```

- `"low"` — faster, cheaper, less thorough
- `"medium"` — balanced (default)
- `"high"` — slower, more thorough reasoning

---

## Keeping secrets safe

A few important security practices for this project:

**Don't commit the storage account key to Git.**
The key is passed as a secure parameter (ARM never logs it), but you still shouldn't store it in your code. Instead, pull it from Azure Key Vault at deploy time:

```powershell
$key = (az keyvault secret show --vault-name <your-keyvault-name> --name storage-key --query value -o tsv)
.\deploy.ps1 ... -StorageAccountKey $key
```

**Treat the Logic App trigger URL like a password.**
The deployment script prints this URL at the end. Anyone who has this URL can call your Logic App. Don't share it publicly.

**The storage key is a `securestring`** in the ARM template, which means Azure won't show it in deployment logs.

---

## Files in this project

```
Azure-Service-Health-Alert-Automation/
├── ServiceHealthAlert.json   # The ARM template — describes all 5 Azure resources
├── deploy.ps1                # The deployment script — run this to set everything up
└── README.md                 # This file
```

---

## Contributing

Pull requests and issues are welcome. Please open an issue first for significant changes.


