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
