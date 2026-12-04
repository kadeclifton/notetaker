customize the WPM typing. let the user who installs customize it to how they type

Context: Murmur's stats (in Settings, the menu bar panel and the desktop widget) show "time saved", worked out as if the person would otherwise type at a fixed 40 words a minute. Keep the time-saved math in MurmurCore as `UsageStats.Summary.minutesSaved(typingAt:)`, taking words a minute as an Int, so it can be unit-tested.
