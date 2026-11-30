<h1 align="center">
  <img src="Resources/AppIcon-preview.png" alt="" width="128" height="128"><br>
  Kilometr
</h1>

Kilometr is a macOS app for tracking work trips and expenses by month. Enter a trip’s distance in kilometres to calculate reimbursement at your chosen rate, enter a train route and its ticket fare, or record another expense in euros. Attach receipt images or PDFs to an entry, then export the month as a single PDF with an itemised report followed by the receipts. Each drive keeps its reimbursement rate, and the report numbers each receipt so you can match it to the expense.

Use **+** below the sidebar to add a month, then choose **Add Expense** to log an expense there. Use **−** to delete the selected month and its entries. You can undo the deletion with ⌘Z.

Choose **Add Train Journey** to record a route, fare, and ticket. Use **Log Office Days** to log several car or train commutes at once, with parking costs or ticket fares and receipts for each date. The gear at the bottom of the sidebar opens Settings. Track each monthly claim as Draft, Submitted, or Paid. Kilometr asks for confirmation before opening a new entry for a Submitted or Paid claim. Click a column heading to sort the entries, and click it again to reverse the order. Click **Mileage rate** above the entries to override the app rate for that month. Changing or clearing the override recalculates that month’s drives. To restore deleted entries and their receipts, press ⌘Z.

Kilometr checks for new releases on launch. Choose **Check for Updates…** from the app menu to check again and open the release page when an update is available.

## Build and run

On macOS 14 or later with Swift 6 installed, run these commands from the repository root:

```sh
./build.sh
open build/Kilometr.app
```
