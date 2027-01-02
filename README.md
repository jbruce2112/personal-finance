# Personal finance

A self-hosted net worth, investment and planning app. One container, one SQLite file, one user.

## Run it

You need Docker with the Compose plugin.

```sh
git clone https://github.com/jbruce2112/personal-finance.git
cd personal-finance
echo "TZ=America/New_York" > .env   # your time zone
docker compose up -d --build
```

Open `http://<server>:8080` and choose a password. Do this right away: until a password is set, anyone on your network can set it.

### Update

```sh
git pull && docker compose up -d --build
```

That builds the image on the server. To download the one CI built instead, sign the server in to GitHub's registry once. Create a [classic personal access token](https://github.com/settings/tokens/new?scopes=read:packages&description=finance-server) with only `read:packages`, then run this and paste the token as the password:

```sh
docker login ghcr.io -u jbruce2112
```

From then on, update with:

```sh
git pull && docker compose pull && docker compose up -d
```

CI publishes from `main` after the checks pass, for x86-64 (amd64) only. On an ARM server, keep building.

The app serves plain HTTP, so use it on a network you trust. To reach it from outside, put it behind a VPN such as WireGuard or Tailscale. Don't forward the port on your router.

**Forgot the password?** Set `APP_PASSWORD` in the container's environment and restart. It replaces the old password and signs out every device. Remove it afterwards.

## Get data in

Press **Import** beside **Add account** on the **Overview** and drop in one or more files. Nothing is saved until you've reviewed it, and any import can be undone. Rows that a later import also contained are kept.

| Format | Notes |
| --- | --- |
| CSV, TSV | Delimiter, encoding, header row, date order, decimal style and signs are detected. Files without a header work too. |
| XLSX | Each sheet is read as its own account. Sheets without data are left out. |
| OFX, QFX | Bank, card, loan and investment statements, OFX 1 and 2. The most reliable choice when a bank offers it. |
| QIF | Bank, cash and card accounts. |

A file can hold transactions, holdings (ticker and quantity) or balances. A history with years or months across the top, one row per account, works as well.

What the importer does for you:

- **Overlapping files are safe.** Rows you already have are recognized by bank ID, or by date, amount and description. Two identical coffees on one day stay two coffees.
- **The same transaction from two formats** is flagged as a possible duplicate and left out unless you tick it.
- **A running balance**, when the file has one, is checked against the amounts and then used to set the account balance.
- **Unreadable rows are listed**, never dropped silently.
- **Column fixes are remembered** for the next file with the same headers, and so is swapping money in and out.
- **It asks before adding an account** that looks like one you have, and warns when a debt goes into something you own or two lines go into one account.

- **Plans aren't records.** Workbook tabs named as plans, budgets or forecasts are left out unless you tick them, and rows dated in the future are never imported.

A holdings file replaces the account's holdings as of its date. Earlier lists are kept as history. You can also edit by hand: on the **Investments** page, **Edit** changes how much each account holds, or removes it, and **Add a holding** adds one. Changes count from today. Open an account there to see its own breakdown.

## Overview

Choose **Net worth**, **Assets** or **Debts** above the chart to see that one over time. The debts line starts on the first day a debt has a balance.

The line under net worth says how much the chosen one changed over the time range you pick. If there's no figure from around the start of the range, it says which day it compares with instead. An **i** beside it means accounts were added since then. Press it to see which, and how much of the change they are.

Open an account to see its own balance over time, with the same ranges: price changes for investments, payments on loans, and house prices for a home that follows them. The chart appears once the account has a value on two days.

An account you've paid off or closed can be marked **Closed** under **Edit account**. Give it a final balance of 0 first, or its last balance keeps counting. Its history stays in the chart, and **Closed accounts** lists it only when it had a balance in the time range you chose.

The eye beside the gear hides dollar amounts and share counts, so you can share a screenshot. Percentages and chart shapes stay, the cash plan, projects and imports show their figures as usual, and names and notes you typed are never hidden. This browser remembers the choice.

## Update balances

The **Overview** says when accounts need an update. **Update balances** lists them all on one page. Type today's balances, press **Save** once, and leave out any you don't have yet.

- **When it asks:** 28 days after the last figure, and 180 days for homes, vehicles and other property. An account that keeps itself up to date isn't asked for, and neither is a loan or mortgage that has reached 0. Open one of those and press **Mark as closed** to take it off the list of debts. A credit card at 0 is still asked for.
- **No change** fills in the last balance.
- **Investments listed by holding** follow their prices, so they need no balance. Tick **Same holdings** if you haven't bought or sold anything, or edit the list.

## How values are worked out

- Bank, card and loan accounts start from the latest known balance and add later transactions. Without any balance, an account isn't counted until you add one.
- Investment accounts are quantity × latest price. Their transactions are kept for reference and don't change the value.
- With automatic prices on, a stock split multiplies the shares you held before it, so past values stay right and you don't need to edit the holding.
- A home can follow house prices in its metro area. On the account's page, choose **Follow house prices**. The latest value you entered then moves with the Federal Housing Finance Agency's quarterly index from the day you entered it. A quarter's figure stands for the middle of that quarter, with a straight line in between, and the value holds still after the newest one. It follows the area, not your house, and small areas can swing from quarter to quarter.
- A loan or mortgage can pay itself down. On the account's page, choose **Set up monthly payments** and enter the rate, the payment and its day of the month. From the latest balance you entered, each payment takes the month's interest out first and lowers the balance by the rest, until nothing is left. It's an estimate: enter the balance from a statement and the payments carry on from there. If you import the loan's transactions, those count up to the last one and the monthly payments take over after it. The current terms are used for the whole history between the balances you entered.
- Debts are stored as negative numbers, so net worth is a plain sum.

## Why net worth changed

The **Overview** splits the latest month's change. **See every month** has twelve months or years at a time; choose a bar for the accounts and holdings behind it. The parts always add up to the whole change.

- **Money added** is the change in your cash, plus holdings you bought less those you sold, at the price on the day the list changed. Reinvested dividends and employer money count here too, because a list of holdings doesn't say where shares came from.
- **Debt paid off** is how much less you owe. The payment also left your cash, so paying a card from checking adds up to nothing.
- **Market moves** are price changes of your holdings, and the house price index for a home that follows it.
- **Gain or deposit**, or **Loss or withdrawal**, is a new total typed over an old one, for an investment account without a list of holdings, or for a home or vehicle. The two look the same there. List an account's holdings and later changes are split.
- **Newly tracked accounts** are first balances. The chart leaves them out.

A change counts on the day it was entered.

## Retirement

**Retirement** works out what you need to retire, what you'll have, and the age the two meet. It needs your birth year. Everything is in today's money.

- **What you'll need** is your monthly spending for a year, plus tax, divided by the withdrawal rate, with one-time costs on top.
- **Paying off the house** drops the loan payment from the spending and adds what you'd still owe as a one-time cost. Without a figure of your own, that's today's mortgage balance.
- **What you'll have** starts from today's investments and steps to each year-end. The current year counts only for the part that's left. Growth after inflation is (1 + return) ÷ (1 + inflation) − 1, and savings are added at the end of the year. An age means the end of the year you turn it.
- **Older figures**, from when there was a basic and a full goal, open as one goal: the full one. Its fixed cost, health insurance and kids become one-time costs, and a partial retirement before the full one is left out.
- **Are you on track?** keeps a copy of the projection when you press **Track this**, then shows whether your investments are ahead of it or behind. Later edits don't move it. This part is in the dollars of each day, so what's expected includes inflation, with a straight line between year-ends. The chart also shows up to two years of real balances from before that day. For the first month it says it's too early to tell.
- **The overview's goal** is the one from this page.
- **Getting to 59½** compares the spending before that age, and your one-time costs, with what's outside retirement accounts and HSAs, if today's split holds.
- **Yearly limits** for the 401(k), IRA and HSA are for people under 50 and are kept in `server/src/retirement.ts`.

Changes show straight away and are kept only when you save. **Save to a file** writes your figures as JSON; keep that file out of this repository.

## Cash plan

**Cash plan** is one year at a time, a row for each dated event: pay, stock vests, bills, projects and loan payments, with the balance after each. Each year carries on from the one before.

- **Lowest point.** The top of the page shows the lowest balance in the year (for this year, the lowest still ahead) and warns when it falls below your cushion.
- **Same day.** Money in counts first, then loan payments, then money out.
- **Moving an event.** Drag it by the handle in front of its date, or focus the handle and use the arrow keys and Enter. It keeps its day of the month in the nearest month that fits where you drop it, or takes the closest day that does. The line shows the new date before you let go, and **Undo** puts it back. Loan payments follow the loan's own schedule, so they don't move.
- **Stock vests** follow stock splits, and use the latest price until the day they vest, then keep that day's price. The what-if buttons lower only the price of future vests; events entered in dollars stay the same.
- **Loan.** Payments repeat monthly with interest taken out first, and stop when it's paid off. An extra payment is all principal, and never more than you owe.
- **Enter real balance**, at the top of the page, takes what an account really held at the end of a day. The plan continues from there and shows how far off it was. A real loan balance gets its own line, too.
- **From your accounts.** In **Plan settings**, the balance can follow an account, or one holding in it, and the loan can follow a loan account. Every balance or list of holdings you save there then counts as a real balance in the plan, starting with the latest one you had. The loan also takes its rate, payment and day of the month from the account when monthly payments are set up there. A figure that agrees with the plan, to the dollar, adds no row. Balances typed earlier stay, and when you stop following an account, so do the ones it gave.
- **Projects** lists projects and costs. A project's event always uses its cost from the list.
- **Saving for.** In **Plan settings**, a year can save for a project. Once that project is done or has a date by then, its cost is in the balance and the target goes away.
- **+ next year** copies the last year's events, except projects and extra loan payments. **Remove**, under **More**, takes the last year off again, with its events, if it hasn't started.
- **Save to a file** and **Load a cash plan file**, under **More**, move the whole plan. Loading replaces it, all or nothing. A plan file holds your real figures, so keep it out of this repository.

It's a projection of one fund you name, so it isn't tied to an account and doesn't change your net worth.

## Projects

**Projects** breaks a bigger job, such as a new deck, into lines with a cost each. The project costs what its lines add up to, and every place that uses it follows: its event and its savings target in the cash plan.

- **Lines** can be ticked off as they're done. Copy rows from a spreadsheet and paste them into an empty line to add them all at once; a checkbox column is read as done, and totals are left out. Drag a line by its handle, or use the arrow keys on it, to change the order.
- **Without lines**, a project has a single cost you type in.
- **Deleting a project** removes its event from the cash plan. Savings targets keep its last name and cost.
- **Files.** A cash plan file holds the projects and their lines.

## App icon

**Settings** has nine app icons to choose from. Each device keeps its own choice: the iPhone app changes its Home Screen icon, the Mac app its Dock icon while it’s open, and the web app its browser tab.

## Versions

**Settings** shows the version, in the web app and in the iPhone app, which also shows the server's. The two are updated separately, so they can differ. The letters and digits after it, such as `1.0 (abc1234)`, are the commit it was built from. They're missing from a build that wasn't given one:

- **Server:** `docker compose build --build-arg COMMIT=$(git rev-parse HEAD)`. CI's images have it.
- **iPhone and Mac apps:** `xcodebuild ... GIT_COMMIT=$(git rev-parse HEAD)`.

For a new version, change `version` in `package.json` and the iPhone and Mac apps' `MARKETING_VERSION` lines in the Xcode project, run `npm install`, and tag the commit.

## iPhone app

`ios` holds a native app for iOS 27 or later. It shows net worth and why it changed, accounts, holdings, the cash plan and retirement, and can update balances and prices. The eye at the top hides dollar amounts and share counts for a screenshot, except on the cash plan. Imports, retirement figures and account details stay in the web app.

To install it you need a Mac with Xcode 27 or later:

1. Open `ios/Finance.xcodeproj`, pick the **Finance** target, then your team under **Signing & Capabilities**.
2. Connect the iPhone, choose it at the top of the window and press **Run**.
3. In the app, enter the address you use for the web app and the same password.

With a paid developer account the install lasts up to a year. With a free Apple account it stops opening after 7 days, until you run it again.

The app talks only to your server. Plain HTTP works for home network and Tailscale addresses; anything else needs HTTPS. The sign-in token is kept in the phone's keychain, and the last figures are saved, encrypted, so they still show when the server is out of reach. Once a screen has loaded, the app also fetches the other tabs, time ranges and open accounts and keeps them the same way, so they open at once and away from home; only what changed is sent again. Signing out removes both.

## Mac app

`ios` also holds a native Mac app, for macOS 27 or later on Apple silicon. It does everything the web app does: net worth and why it changed, accounts and balances, investments, retirement, the cash plan, projects, importing files, and settings with backups. It can also choose a new server's password, hide amounts for a screenshot (except on the cash plan, projects and imports) and lock with Touch ID. Drag bank files onto the **Import files** page, or press ⌘O.

To install it, on the Mac:

```sh
xcodebuild -project ios/Finance.xcodeproj -scheme FinanceMac -configuration Release -derivedDataPath /tmp/finances-mac DEVELOPMENT_TEAM=<your team ID> GIT_COMMIT=$(git rev-parse HEAD) -allowProvisioningUpdates build
cp -R /tmp/finances-mac/Build/Products/Release/Finances.app /Applications/
```

Like the iPhone app it talks only to your server, keeps its sign-in token in the keychain and saves the last figures for when the server is out of reach. It needs signing with a developer account, which is what lets it use the keychain.

## Privacy

The app makes no outside requests by default. **Settings > Automatic prices** turns on lookups from Yahoo Finance, which send ticker symbols and a date range only. That endpoint is unofficial and may stop working; the last known prices are kept if it does.

**Follow house prices**, on a home's page, downloads one public file from fhfa.gov, weekly while a home follows it. The file covers every metro area, so the request doesn't say which one is yours.

## Backups

The server saves copies in `/data/backups` by itself, and checks that each one opens and reads cleanly:

- **Every day**, keeping the newest 14 as `finance-<date>.db`.
- **Before an update that changes the database**, keeping the newest 5 as `before-upgrade-<date>-v<version>.db`. If that copy can't be saved, the app doesn't start and the database is left as it was; `docker compose logs` has the reason.

If a daily copy fails, the **Overview** page says so. **Settings**, behind the gear, lists the copies and can download any of them. They share a disk with the app, so a download kept elsewhere is what helps if the disk fails.

To restore one of the saved copies, list them and put its name in `BACKUP`:

```sh
docker compose run --rm --no-deps finance ls /data/backups
BACKUP=finance-2027-01-15.db
docker compose stop
docker compose run --rm --no-deps finance sh -c "test -f '/data/backups/$BACKUP' && rm -f /data/finance.db-wal /data/finance.db-shm && cp '/data/backups/$BACKUP' /data/finance.db"
docker compose up -d
```

To restore a downloaded file, saved as `backup.db`:

```sh
docker compose stop
docker compose run --rm --no-deps -v "$PWD/backup.db:/restore.db:ro" finance sh -c 'rm -f /data/finance.db-wal /data/finance.db-shm && cp /restore.db /data/finance.db'
docker compose up -d
```

Restoring replaces everything entered since that copy, and the password goes back to the one used then. A copy from before an upgrade is upgraded again when the app starts.

## Develop

```sh
npm install
npm run dev:server   # API on :8080, data in server/data
npm run dev:web      # web app on :5173
npm test
swift test --package-path ios   # the iPhone and Mac apps' shared code; also runs on Linux. FINANCE_SERVER=<a seeded server> adds the real one
```

What the iPhone and Mac apps say and work out lives in `ios/Shared/Core`, what both draw in `ios/Shared/Views`, and each app's own screens in `ios/Finance` and `ios/Mac`. `ios/CoreTests` tests `Core`. CI runs those tests on every pull request and push, against a server filled with made-up figures by `ios/seed.mjs`, and lists their coverage. The **iPhone app** workflow checks that both apps build, on pull requests that touch `ios`. Nothing opens the app's screens, so look at them in a simulator, or on the Mac, after changing one; the same seed gives you something to look at.

`server/src/import` holds the file readers (`parse`, `ofx`, `qif`, `grid`) and the review and commit logic (`pipeline`). `server/src/valuation.ts` works out account values and `server/src/retirement.ts` works out retirement. There used to be a Plan page with what-if plans and goals. Saved ones stay in the database, `plans.ts` and `projection.ts` still serve them to older iPhone apps, and **Settings** can save the plans to a file. Tests use made-up data; never commit real statements.
