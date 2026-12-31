# Olyn AI in Rolyn

Open **Settings → Planning → Olyn AI**, or select it as a Home shortcut. The chat lives in memory for the current workspace and account. Leaving the screen, clearing the chat, or changing scope clears the conversation.

## Saving an expense

Type a positive amount, a currency code or unambiguous symbol, and a short description. For example, `200 zł кофе` saves an expense of 200 PLN with the memo `кофе`. The composer labels the action as **Save expense** before submission. The receipt appears after the store commits the expense.

The selected account takes precedence and must match the entered currency. When Home shows all accounts, Olyn uses a matching main account or the sole matching account. Multiple matching accounts without a matching main account require an explicit selection on Home. Entries use the normal workspace transaction store and are visible in Home, history and statistics.

## Questions and scope

Olyn recognizes complete requests for spending, income, top expense categories, balance, budgets, subscriptions and a saved loan. Spending questions can specify the current or previous cycle, all recorded history, or a range of up to twelve trailing calendar months. It also understands overpayment requests such as `What would an extra 200 a month do for my loan?`. **What can I ask?** shows the available topics.

The chat reads a fresh local summary through the workspace router for each supported question. In on-device mode, these replies come from Rolyn's calculations and fixed templates. Currencies remain separate. Loan scenarios are estimates based on the saved terms. Unsupported requests receive a fixed reply before the app reads or writes the ledger.

## Answer models

Models need iOS 27 or macOS 27. On older systems Rolyn answers with its fixed replies, and the chat has no model menu.

A typed expense is always saved by Rolyn itself. For every other question Olyn asks a model, which gets the user's own words and calls Rolyn's tools: balances, spending (three cycles, or 1 to 24 trailing months, or all history), budgets, subscriptions, the saved loan and loan overpayment scenarios. Each tool call reads the ledger again in the current scope. The instructions allow only numbers from tool results, keep currencies separate and keep the topic to Rolyn finances. One session lasts for one chat. Clearing the chat, changing scope or changing the model ends it.

**On device** is the default. It is free, and nothing is sent anywhere. Rolyn itself answers the questions it recognizes, with exact figures, in English, Russian, Polish and Ukrainian. Apple's Foundation Models framework gets the rest. Apple's model does not support every language, so it replies in English when the question is in another one. It also invents an amount now and then, mostly when it skips the tools. `OlynFigures` compares every amount and percentage in its reply with the tool results and drops a reply with an unknown one; Rolyn's fixed reply is shown instead.

**Your own key** is optional. The user picks Claude, OpenAI, Gemini, OpenRouter or a server that speaks the OpenAI chat completions protocol, such as Ollama or LM Studio at home, and pays that service directly. Rolyn has no account and no server in between.

- The key screen says what the service receives. **Allow and connect** is the consent. Nothing but the key check leaves the device before it.
- The key is stored in the Keychain of this device only. It is not in iCloud, in backups, in the app's export or in logs. Erasing all data removes it.
- An address needs `https`. Plain `http` works only for the home network and this device. `OlynHTTP` refuses redirects, so a key cannot follow one to another host.
- Claude goes through `ClaudeForFoundationModels`, everything else through `ChatCompletionsModel`.

The order is the user's own model, then the device, then Rolyn's local templates. The status under the composer names the one that answered, and its menu explains a failure.

## Validation

Generate the project with `Tools/generate-project.sh`. Run `OlynChatTests` for exact amounts, account scope, repeated taps and rejection of out-of-scope requests. Run `AssistantContextTests` for snapshot scope and financial calculations. `OlynConnectionTests` covers addresses, errors and key storage, `OlynFiguresTests` covers invented amounts, and `ChatCompletionsModelTests` runs the whole tool loop against a fake server on this Mac. `AskUITests` exercises a saved expense, the local refusal, connecting and removing an own server, and the composer at the largest accessibility size. UI tests use `--ui-testing` in a normally signed DEBUG Simulator build with an isolated store.
