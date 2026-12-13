import { test, expect } from "@playwright/test";
test("new account can navigate all workspaces and save profile and consent", async ({
  page,
}) => {
  const errors: string[] = [];
  page.on("pageerror", (e) => errors.push(e.message));
  await page.goto("/login");
  await page.getByText("Need an account? Create one").click();
  await page
    .getByLabel("Email", { exact: true })
    .fill(`browser-${Date.now()}@example.test`);
  await page.getByLabel("Full name", { exact: true }).fill("Browser Test");
  await page
    .getByLabel("Password", { exact: true })
    .fill("browser-test-password");
  await page
    .getByRole("button", { name: "Create account", exact: true })
    .click();
  await expect(page.getByRole("heading", { name: /Good/ })).toBeVisible();
  await expect(
    page.getByText("No doses are scheduled for today. Add a schedule to see upcoming doses here."),
  ).toBeVisible();
  for (const name of [
    "Medicines",
    "Stock",
    "Prescription scan",
    "AI assistant",
    "Safety centre",
    "Knowledge base",
    "Profile",
    "Settings",
  ]) {
    await page.getByRole("navigation").getByRole("link", { name, exact: true }).click();
    await expect(page.locator("h1")).toBeVisible();
  }
  await page.getByRole("button", { name: "Save settings" }).click();
  await expect(page.getByText("Settings saved.")).toBeVisible();
  await page.getByRole("link", { name: "Profile", exact: true }).click();
  await page.getByLabel("Date of birth").fill("1990-01-01");
  await page.getByRole("button", { name: "Save profile" }).click();
  await expect(page.getByText("Profile saved.")).toBeVisible();
  expect(errors).toEqual([]);
});
test("medicine schedule and stock remain connected", async ({ page }) => {
  await page.goto("/login");
  await page.getByText("Need an account? Create one").click();
  await page
    .getByLabel("Email", { exact: true })
    .fill(`medicine-${Date.now()}@example.test`);
  await page.getByLabel("Full name", { exact: true }).fill("Medicine Test");
  await page
    .getByLabel("Password", { exact: true })
    .fill("browser-test-password");
  await page
    .getByRole("button", { name: "Create account", exact: true })
    .click();
  await expect(
    page.getByText("No doses are scheduled for today. Add a schedule to see upcoming doses here."),
  ).toBeVisible();
  await page.getByRole("link", { name: "Medicines", exact: true }).click();
  await page.getByRole("button", { name: "Add medicine", exact: true }).click();
  await page.getByLabel("Medicine name", { exact: true }).fill("Test medicine");
  await page.getByLabel("Strength", { exact: true }).fill("10 mg");
  await page
    .getByRole("button", { name: "Save medicine", exact: true })
    .click();
  await expect(
    page.getByRole("heading", { name: "Test medicine", exact: true }),
  ).toBeVisible();
  await page.getByRole("link", { name: "Stock", exact: true }).click();
  await page.getByRole("button", { name: "Add stock →", exact: true }).click();
  await page.getByLabel("Quantity", { exact: true }).fill("5");
  await page.getByRole("button", { name: "Add ledger entry", exact: true }).click();
  await expect(page.locator(".stock-number")).toContainText("5");
  await page.getByRole("button", { name: "Close", exact: true }).click();
  await page
    .getByRole("link", { name: "Dashboard", exact: true })
    .click();
  await page
    .getByRole("button", { name: "Create schedule", exact: true })
    .click();
  await page
    .getByRole("combobox", { name: "Medicine", exact: true })
    .selectOption({ label: "Test medicine" });
  await page
    .getByRole("button", { name: "Create schedule", exact: true })
    .last()
    .click();
  await expect(
    page.getByRole("button", { name: "Taken", exact: true }),
  ).toBeVisible();
  await page.getByRole("button", { name: "Taken", exact: true }).click();
  await expect(page.locator(".timeline button.selected")).toHaveText("Taken");
  await page.getByRole("link", { name: "Stock", exact: true }).click();
  await expect(page.locator(".stock-number")).toContainText("4");
  await page
    .getByRole("link", { name: "Dashboard", exact: true })
    .click();
  await page.getByRole("button", { name: "Skip", exact: true }).click();
  await expect(page.locator(".timeline button.selected")).toHaveText("Skip");
  await page.getByRole("link", { name: "Stock", exact: true }).click();
  await expect(page.locator(".stock-number")).toContainText("5");

  await page.getByRole("link", { name: "Dashboard", exact: true }).click();
  const savedSchedule = page.locator(".schedule-row").filter({ hasText: "Test medicine" });
  await savedSchedule.getByRole("button", { name: "Edit" }).click();
  await page.getByLabel("Time", { exact: true }).fill("23:59");
  await page.getByRole("button", { name: "Save schedule", exact: true }).click();
  await expect(savedSchedule).toContainText("23:59");

  await page.getByRole("link", { name: "Medicines", exact: true }).click();
  const medCard = page.locator(".med-card").filter({ hasText: "Test medicine" });
  await expect(medCard).toContainText("23:59");
  await medCard.getByRole("button", { name: "Edit", exact: true }).click();
  await expect(page.getByLabel("Schedule time 1")).toHaveValue("23:59");
  await page.getByLabel("Schedule time 1").fill("22:30");
  await page.getByRole("button", { name: "Save medicine", exact: true }).click();
  await expect(medCard).toContainText("22:30");

  await page.getByRole("button", { name: "Discontinue", exact: true }).click();
  await expect(medCard.getByText("discontinued", { exact: true })).toBeVisible();
  await page.getByRole("link", { name: "Dashboard", exact: true }).click();
  await expect(page.locator(".timeline button.selected")).toHaveText("Skip");
  await expect(page.locator(".timeline .dose-row")).toHaveCount(1);
  await expect(savedSchedule).toContainText("Medicine paused");
});

test("allergies and conditions can be edited with feedback", async ({ page }) => {
  await page.goto("/login");
  await page.getByText("Need an account? Create one").click();
  await page.getByLabel("Email", { exact: true }).fill(`records-${Date.now()}@example.test`);
  await page.getByLabel("Full name", { exact: true }).fill("Records Test");
  await page.getByLabel("Password", { exact: true }).fill("browser-test-password");
  await page.getByRole("button", { name: "Create account", exact: true }).click();
  await page.getByRole("link", { name: "Profile", exact: true }).click();

  await page.getByPlaceholder("Allergy name").fill("Synthetic pollen");
  await page.getByPlaceholder("Reaction (optional)").fill("Itching");
  await page.getByRole("button", { name: "Add", exact: true }).first().click();
  const allergy = page.locator(".grid-two.lower > .card").nth(0).locator(".record").first();
  await expect(allergy).toContainText("Itching");
  await allergy.getByRole("button", { name: "Edit" }).click();
  await allergy.getByLabel("Name").fill("Synthetic grass");
  await allergy.getByLabel("Reaction").fill("Rash");
  await allergy.getByRole("button", { name: "Save", exact: true }).click();
  await expect(page.locator(".grid-two.lower > .card").nth(0).locator(".record").first()).toContainText("Rash");

  await page.getByPlaceholder("Condition name").fill("Synthetic condition");
  await page.getByRole("button", { name: "Add", exact: true }).last().click();
  const condition = page.locator(".grid-two.lower > .card").nth(1).locator(".record").first();
  await expect(condition).toBeVisible();
  await condition.getByRole("button", { name: "Edit" }).click();
  await condition.getByLabel("Name").fill("Synthetic condition revised");
  await condition.getByLabel("Notes").fill("Updated synthetic note");
  await condition.getByRole("button", { name: "Save", exact: true }).click();
  await expect(page.locator(".grid-two.lower > .card").nth(1).locator(".record").first()).toContainText("Updated synthetic note");
});
