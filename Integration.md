# Integration
How to show Status Light™ information in other applications.

## Android Home Screen Widget with HTTP Shortcuts
[HTTP Shortcuts](https://http-shortcuts.rmy.ch/) is a free, open-source Android app without ads.
It can periodically call the [`counts.php`](./host/src/counts.php) endpoint and show the result in a home screen widget.

The widget shows the number of signals per status, and the time of the last update, e.g.:

```
🟡 1  🟢 5  ⚫ 1
10:36
```

Statuses without any signals are omitted.
No access token is needed, because `counts.php` is freely accessible.

The names of menus and settings are those of the English version 4.11.0 of the app.
Other versions might differ slightly.

### 1. Install the App
Install **HTTP Shortcuts** from Google Play or F-Droid.
It requires Android 8 or later.

### 2. Create the Variable
1. In the app's main menu, open **Global Variables** and add a **Static Variable**.
   The widget can only display variables of this type.
2. Name it `statuslight` and save.

### 3. Create the Shortcut
1. Add a new shortcut and choose **Create from scratch**, if asked, then **Regular HTTP Shortcut**.
2. Name it `Status Light`.
3. Under **Basic Request Settings**, keep the method as GET, and enter the URL `https://<your-server>/counts.php`.

### 4. Add the Scripts
Open **Scripting** in the shortcut's settings.

**Run on Success:**

```javascript
const c = JSON.parse(response.body);
const icons = [["4", "🔴"], ["3", "🟡"], ["2", "🟢"], ["1", "⚪"], ["0", "⚫"]];
const parts = icons.filter(i => c[i[0]] > 0).map(i => i[1] + " " + c[i[0]]);
const t = new Date();
const time = ("0" + t.getHours()).slice(-2) + ":" + ("0" + t.getMinutes()).slice(-2);
setVariable("statuslight", (parts.join("  ") || "no signals") + "\n" + time);
```

**Run on Failure**, so that an outdated status does not stay visible:

```javascript
const t = new Date();
const time = ("0" + t.getHours()).slice(-2) + ":" + ("0" + t.getMinutes()).slice(-2);
setVariable("statuslight", "❌ no data\n" + time);
```

### 5. Turn off Pop-ups
Under **Response Handling**, choose **Show nothing (run silently)** for both success and failure.

### 6. Set the Refresh Interval
Under **Trigger & Execution Settings**:

1. Set **Run repeatedly** to every 15 minutes.
   The shortest available interval is 10 minutes.
2. If asked, allow the app to draw over other apps.
   The app needs this to run shortcuts repeatedly in a reliable way.
3. Leave **Execution Mode** on **Run in foreground** at first.
   If the refreshes interrupt you, try **Run in background (experimental)**, which shows a notification while the shortcut is running.

Save the shortcut and run it once by hand.
Then check that `statuslight` has a value under **Global Variables**.

### 7. Add the Widget
1. Long-press the home screen, open **Widgets**, and pick **Variable Widget** of HTTP Shortcuts.
2. Set **Global Variable** to `statuslight`.
3. Set **When clicked, run shortcut** to `Status Light`, so that a tap refreshes the widget.
4. Choose the font size, and optionally a title and a background, and confirm.

### 8. Exclude the App from Battery Optimization
In the app's settings, enable **Exclude from Battery Optimization**.
Refreshes can still be a few minutes late, so do not rely on the widget for urgent alerts.

### Troubleshooting
| Symptom | Cause and solution |
|---|---|
| Widget shows `-` | The variable is empty. Run the shortcut once. |
| Widget shows `???` | The variable no longer exists. Create it again, and reconfigure the widget. |
| "Variable error" message | The variable's name does not exactly match `statuslight`. |
| Widget shows `❌ no data` | The request failed. Open the `counts.php` URL in the phone's browser to check that it is reachable. |
| The time is outdated | The refresh is not running. Check steps 6 and 8. |

## Android Lock Screen Widget with HTTP Shortcuts
The widget described in [Android Home Screen Widget with HTTP Shortcuts](#android-home-screen-widget-with-http-shortcuts) can also be used on the lock screen, if the device supports lock screen widgets.
Set up the variable and the shortcut as described there first.

* **Pixel phones** support lock screen widgets since Android 16 QPR2.
  The widgets are on a separate page, which you reach by swiping from the lock screen.
* On **devices of other brands**, the support depends on the manufacturer.

To add the widget on a Pixel phone:

1. Enable lock screen widgets in the Android settings, under **Display & touch**.
2. On the lock screen, swipe to the widgets page, and add the **Variable Widget** of HTTP Shortcuts.
3. Configure it in the same way as the home screen widget.

Tapping the widget to refresh it might require unlocking the device first.

The number of signals per status is visible to anyone who can see the locked device.

## iPad and iPhone Home Screen Widget with Scriptable
[Scriptable](https://scriptable.app/) is a free app to create widgets with JavaScript.
Its in-app purchases are optional tips.
A single script calls the [`counts.php`](./host/src/counts.php) endpoint and draws the widget.

The widget shows the number of signals per status, one status per line, and the time of the last update, e.g.:

```
🟡 1
🟢 5
⚫ 1
10:36
```

Statuses without any signals are omitted.
No access token is needed, because `counts.php` is freely accessible.

### 1. Install the App
Install [**Scriptable** from the App Store](https://apps.apple.com/app/scriptable/id1405459188).
It requires iPadOS 17 or iOS 17, or later.

### 2. Create the Script
Create a new script, name it `Status Light`, and paste the following code.
Replace `<your-server>` with the address of your server.

```javascript
const url = "https://<your-server>/counts.php";
const icons = [["4", "🔴"], ["3", "🟡"], ["2", "🟢"], ["1", "⚪"], ["0", "⚫"]];

let lines;
try {
  const request = new Request(url);
  request.timeoutInterval = 15;
  const c = await request.loadJSON();
  if (request.response.statusCode !== 200) throw new Error("HTTP error");
  lines = icons.filter(i => c[i[0]] > 0).map(i => i[1] + " " + c[i[0]]);
  if (lines.length === 0) lines = ["no signals"];
} catch (e) {
  lines = ["❌ no data"];
}

const widget = new ListWidget();
for (const line of lines) {
  widget.addText(line).font = Font.mediumSystemFont(20);
}
widget.addSpacer(6);
const updated = widget.addDate(new Date());
updated.applyTimeStyle();
updated.font = Font.systemFont(12);
widget.refreshAfterDate = new Date(Date.now() + 15 * 60 * 1000);

Script.setWidget(widget);
if (!config.runsInWidget) await widget.presentSmall();
Script.complete();
```

Optionally, add a button to refresh the widget, by inserting this line before `Script.setWidget(widget);`:

```javascript
widget.addRefreshButton("Refresh");
```

### 3. Test the Script
Run the script in the app.
It shows a preview of the widget.

### 4. Add the Widget
1. Touch and hold the home screen, and add a small **Scriptable** widget.
2. Edit the widget, and choose the script `Status Light`.

### Refresh Interval
The script asks for a refresh no sooner than every 15 minutes, but the operating system decides when it actually happens.
It can take longer, e.g. when the battery is low or when you rarely look at the widget, so do not rely on the widget for urgent alerts.

### Troubleshooting
| Symptom | Cause and solution |
|---|---|
| Widget shows `❌ no data` | The request failed. Open the `counts.php` URL in the device's browser to check that it is reachable. |
| The time is outdated | The operating system has not refreshed the widget yet. Run the script in the app to check that it works. |

## iPad and iPhone Lock Screen Widget with Scriptable
The script described in [iPad and iPhone Home Screen Widget with Scriptable](#ipad-and-iphone-home-screen-widget-with-scriptable) can also be used on the lock screen, with the changes below.
It requires iPadOS 17 or iOS 17, or later.
The documentation of Scriptable only mentions iPhones for lock screen widgets, so check whether they are offered on your iPad.

Lock screen widgets are generally shown in a single tint, so the colors of the status symbols cannot be told apart.
They also have little space.
The changed script therefore shows letters in a single line on the lock screen, e.g.:

```
Y 1  G 5  Bk 1
10:36
```

| Letters | Status |
|---|---|
| `R` | 🔴 Red |
| `Y` | 🟡 Yellow |
| `G` | 🟢 Green |
| `Gy` | ⚪ Grey |
| `Bk` | ⚫ Black |

The home screen widget keeps its look, so the same script can be used for both.

### 1. Change the Script
Insert this before `const widget = new ListWidget();`:

```javascript
if (config.runsInAccessoryWidget) {
  const letters = { "🔴": "R", "🟡": "Y", "🟢": "G", "⚪": "Gy", "⚫": "Bk", "❌": "!" };
  lines = [lines.map(l => l.split(" ").map(p => letters[p] || p).join(" ")).join("  ")];
}
```

Then replace the line starting with `widget.addText(line)` by this one, to use a smaller font on the lock screen:

```javascript
  widget.addText(line).font = Font.mediumSystemFont(config.runsInAccessoryWidget ? 14 : 20);
```

If you added the optional refresh button, show it on the home screen only:

```javascript
if (!config.runsInAccessoryWidget) widget.addRefreshButton("Refresh");
```

### 2. Add the Widget
1. Touch and hold the lock screen, and tap **Customize**.
2. Add the rectangular **Scriptable** widget.
3. Tap the widget, and choose the script `Status Light`.

The number of signals per status is visible to anyone who can see the locked device.
