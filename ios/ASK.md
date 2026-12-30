# Olyn AI in Rolyn

Open **Settings → Planning → Olyn AI**, or select it as a Home shortcut. The chat lives in memory for the current workspace and account. Leaving the screen, clearing the chat, or changing scope clears the conversation.

## Saving an expense

Type a positive amount, a currency code or unambiguous symbol, and a short description. For example, `200 zł кофе` saves an expense of 200 PLN with the memo `кофе`. The composer labels the action as **Save expense** before submission. The receipt appears after the store commits the expense.

The selected account takes precedence and must match the entered currency. When Home shows all accounts, Olyn uses a matching main account or the sole matching account. Multiple matching accounts without a matching main account require an explicit selection on Home. Entries use the normal workspace transaction store and are visible in Home, history and statistics.

## Questions and scope

Olyn recognizes complete requests for spending, income, top expense categories, balance, budgets, subscriptions and a saved loan. Spending questions can specify the current or previous cycle, all recorded history, or a range of up to twelve trailing calendar months. It also understands overpayment requests such as `What would an extra 200 a month do for my loan?`. **What can I ask?** shows the available topics.

The chat reads a fresh local summary through the workspace router for each supported question. In on-device mode, replies come from Rolyn's calculations and fixed templates. Currencies remain separate. Loan scenarios are estimates based on the saved terms. Unsupported requests receive a fixed reply before the app reads or writes the ledger.

## Claude agent

Claude needs iOS 27 or macOS 27. On older systems Rolyn answers with its local templates and the chat has no Claude menu.

Claude answers every question except a typed expense. It gets the user's own words, in any language, and calls read-only Rolyn tools: balances, spending (three cycles, or 1 to 24 trailing months, or all history), budgets, subscriptions, the saved loan and loan overpayment scenarios. Each tool call re-reads the ledger in the current scope. The instructions allow only numbers from tool results, keep currencies separate and keep the topic to Rolyn finances. Claude has no write tools.

The model is Claude Haiku 5.5 through App Attest. `ClaudeAssistant.clientID` is public and works only in the released app: Apple attests the team and the bundle ID. A build of your own answers with the on-device model or the local templates; to use Claude in it, register your app with Anthropic and put in your own client ID. One session lasts for one chat, so follow-up questions keep their context. Clearing the chat or changing scope ends the session.

The first question asks for consent: the question and the figures it needs go to Anthropic. **On device only** switches to Rolyn's local templates. When Claude is unavailable (Simulator, no network, App Attest failure), Rolyn answers with the local template and the status under the composer says so.

## Validation

Generate the project with `Tools/generate-project.sh`. Run `OlynChatTests` for exact amounts, account scope, repeated taps and rejection of out-of-scope requests. Run `AssistantContextTests` for snapshot scope and financial calculations. `AskUITests` exercises a saved expense, the local refusal and the composer at the largest accessibility size. UI tests use `--ui-testing` in a normally signed DEBUG Simulator build with an isolated store.
