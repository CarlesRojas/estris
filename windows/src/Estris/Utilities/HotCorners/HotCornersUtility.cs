using System.Runtime.InteropServices;
using Estris.Core;
using Estris.Ui;
using Estris.Utilities.Remap;
using Estris.Utilities.WindowSnapping;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Markup;
using static Estris.Core.Loc;
using static Estris.Core.Native;

namespace Estris.Utilities.HotCorners;

/// Pushing the pointer into a corner of a screen runs that corner's action, as macOS's Hot
/// Corners, and each display can have its own. The actions toggle (Win+Tab…), so a second push
/// undoes the first. A corner counts only where the pointer stops: one shared with the screen
/// next to it doesn't. While Task View is in front only its own corner works, and any other
/// corner forgets the shown desktop.
public sealed partial class HotCornersUtility(AppLog log) : IUtility
{
    private const int Win = 0x5B, VkA = 0x41, VkM = 0x4D, VkN = 0x4E, VkS = 0x53, VkW = 0x57;
    /// How long Search waits for Start to open on the corner's screen before switching it to search.
    private const int StartOpenMilliseconds = 1000, StartPollMilliseconds = 20;
    /// Start and Search, which share a window.
    private static readonly HashSet<string> StartApps = ["searchhost.exe", "startmenuexperiencehost.exe"];
    private const int VK_LBUTTON = 1, VK_RBUTTON = 2, VK_MBUTTON = 4;
    private const int QUNS_BUSY = 2, QUNS_RUNNING_D3D_FULL_SCREEN = 3, QUNS_PRESENTATION_MODE = 4;
    /// How near a corner, in pixels, counts as in it.
    private const int Tolerance = 1;
    /// How far the pointer must go from a corner, in logical pixels, before it can fire again, so
    /// a nudge at the corner doesn't undo what the push did.
    private const int ReArmDistance = 24;
    /// Screens are listed again this often, from the pointer's own moves.
    private const long ScreensRefreshMilliseconds = 2000;
    /// The shell's own windows cover the screen too (the desktop, Task View, Start), and a second
    /// push must still undo them.
    private static readonly HashSet<string> ShellApps =
        ["explorer.exe", "startmenuexperiencehost.exe", "searchhost.exe", "searchapp.exe", "shellexperiencehost.exe", "widgets.exe"];
    /// Task View's window, on Windows 11 and on Windows 10.
    private static readonly HashSet<string> TaskViewClasses = ["XamlExplorerHostIslandWindow", "MultitaskingViewFrame"];
    /// What is in front once the desktop shows: the desktop itself or a taskbar.
    private static readonly HashSet<string> DesktopClasses = ["Progman", "WorkerW", "Shell_TrayWnd", "Shell_SecondaryTrayWnd"];

    public string Id => "hotCorners";
    public string Title => "Hot Corners";
    public string Glyph => "";
    public UtilityGroup Group => UtilityGroup.WindowsAndApps;
    public string[] Keywords => ["corners", "hot", "screen", "desktop", "task view", "pointer", "mouse", "edge"];
    public Setting<bool> Enabled { get; } = SettingsStore.Shared.Get("hotCornersEnabled", false);

    private readonly HotCornersSettings settings = new();
    private DispatcherQueueTimer? delayTimer;
    private bool isListening;

    // Hook thread only.
    private List<Display> screens = [];
    private long screensAt;
    private Corner? latched;
    private RECT latchedBounds;

    // Shared: each push gets a number, and only the latest may still fire.
    private int generation;
    private int pendingGeneration;

    // UI thread only.
    private HotCornerAction pendingAction;
    private POINT pendingPoint;
    /// A corner showed the desktop, and nothing has been opened since.
    private bool isDesktopShown;
    /// The windows it took away, front-most first.
    private List<nint> desktopWindows = [];

    public void Start()
    {
        delayTimer = App.Ui.CreateTimer();
        delayTimer.IsRepeating = false;
        delayTimer.Tick += (_, _) => Fire(pendingGeneration, pendingAction, pendingPoint);
        Enabled.Changed += Apply;
        foreach (var corner in Enum.GetValues<Corner>()) settings.For(corner).Changed += Apply;
        settings.SeparatesDisplays.Changed += Apply;
        settings.PerDisplay.Changed += Apply;
        Apply();
    }

    public void Stop() => Listen(false);

    /// Listens to the pointer only while on with something in a corner.
    private void Apply() => Listen(Enabled.Value && settings.HasAny);

    private void Listen(bool listens)
    {
        if (listens == isListening) return;
        isListening = listens;
        if (listens) InputHooks.Subscribe(OnMouse);
        else
        {
            InputHooks.Unsubscribe(OnMouse);
            Interlocked.Increment(ref generation);
            delayTimer?.Stop();
        }
        log.Add(Title, listens ? "watching the corners" : "stopped watching the corners");
    }

    /// On the hook thread: keep it quick. Anything that acts goes to the UI thread.
    private void OnMouse(MouseEvent e)
    {
        if (e.Action != MouseAction.Move || e.IsOwn) return;
        if (screens.Count == 0 || Environment.TickCount64 - screensAt > ScreensRefreshMilliseconds)
        {
            screens = Displays.All();
            screensAt = Environment.TickCount64;
        }
        if (screens.Count == 0) return;

        // The hook can report the pointer past the edge it is pushed against.
        var (screen, x, y) = Nearest(e.X, e.Y);
        var hit = HitCorner(screen.Bounds, x, y);

        if (latched is { } held)
        {
            var (cornerX, cornerY) = CornerPoint(latchedBounds, held);
            var reArm = ReArmDistance * (int)screen.Dpi / 96;
            var isWaiting = Volatile.Read(ref pendingGeneration) == Volatile.Read(ref generation);
            // Gone far enough, or left before the delay was up: the next push counts.
            if (Math.Abs(x - cornerX) > reArm || Math.Abs(y - cornerY) > reArm || (isWaiting && hit != held))
            {
                latched = null;
                Interlocked.Increment(ref generation);
            }
            return;
        }
        if (hit is not { } corner) return;
        latched = corner;
        latchedBounds = screen.Bounds;
        var action = settings.CornersOf(screen.Id)[corner];
        var (pointX, pointY) = CornerPoint(screen.Bounds, corner);
        var point = new POINT { X = pointX, Y = pointY };
        if (action == HotCornerAction.Nothing) return;
        var push = Interlocked.Increment(ref generation);
        var delay = settings.Delay.Value;
        if (delay > 0) Volatile.Write(ref pendingGeneration, push);
        App.Ui.TryEnqueue(() =>
        {
            if (delay <= 0) Fire(push, action, point);
            else if (delayTimer is not null)
            {
                pendingAction = action;
                pendingPoint = point;
                delayTimer.Stop();
                delayTimer.Interval = TimeSpan.FromMilliseconds(delay);
                delayTimer.Start();
            }
        });
    }

    /// The screen the point is on, or the nearest one, with the point moved onto it.
    private (Display Screen, int X, int Y) Nearest(int x, int y)
    {
        var best = screens[0];
        var (bestX, bestY, bestDistance) = (0, 0, long.MaxValue);
        foreach (var screen in screens)
        {
            var b = screen.Bounds;
            var cx = Math.Clamp(x, b.Left, b.Right - 1);
            var cy = Math.Clamp(y, b.Top, b.Bottom - 1);
            var distance = (long)(cx - x) * (cx - x) + (long)(cy - y) * (cy - y);
            if (distance >= bestDistance) continue;
            (best, bestX, bestY, bestDistance) = (screen, cx, cy, distance);
        }
        return (best, bestX, bestY);
    }

    /// The corner of that screen the point is in, if the pointer stops there: past either of its
    /// edges is no other screen.
    private Corner? HitCorner(RECT b, int x, int y)
    {
        var isLeft = x <= b.Left + Tolerance;
        var isRight = x >= b.Right - 1 - Tolerance;
        var isTop = y <= b.Top + Tolerance;
        var isBottom = y >= b.Bottom - 1 - Tolerance;
        if (!(isLeft || isRight) || !(isTop || isBottom)) return null;
        var corner = (isTop, isLeft) switch
        {
            (true, true) => Corner.TopLeft,
            (true, false) => Corner.TopRight,
            (false, true) => Corner.BottomLeft,
            _ => Corner.BottomRight,
        };
        var (cornerX, cornerY) = CornerPoint(b, corner);
        var outX = isLeft ? b.Left - 1 : b.Right;
        var outY = isTop ? b.Top - 1 : b.Bottom;
        return IsOnScreen(outX, cornerY) || IsOnScreen(cornerX, outY) ? null : corner;
    }

    private static (int X, int Y) CornerPoint(RECT b, Corner corner) => corner switch
    {
        Corner.TopLeft => (b.Left, b.Top),
        Corner.TopRight => (b.Right - 1, b.Top),
        Corner.BottomLeft => (b.Left, b.Bottom - 1),
        _ => (b.Right - 1, b.Bottom - 1),
    };

    private bool IsOnScreen(int x, int y) =>
        screens.Any(s => x >= s.Bounds.Left && x < s.Bounds.Right && y >= s.Bounds.Top && y < s.Bounds.Bottom);

    /// On the UI thread, if this push is still the latest.
    private void Fire(int push, HotCornerAction action, POINT corner)
    {
        if (push == 0 || Volatile.Read(ref generation) != push) return;
        Volatile.Write(ref pendingGeneration, 0);
        // Dragging into a corner, as Window Snapping does, isn't a push.
        if (IsButtonHeld()) return;
        if (settings.IgnoresFullScreen.Value && IsFullScreenAppInFront(corner))
        {
            log.Add(Title, "a full-screen app is in front: not acting");
            return;
        }
        var front = WindowNative.ClassName(GetForegroundWindow());
        if (action != HotCornerAction.TaskView && TaskViewClasses.Contains(front))
        {
            log.Add(Title, "Task View is in front: only its corner works");
            return;
        }
        log.Add(Title, $"{action}");
        if (action == HotCornerAction.ShowDesktop) ToggleDesktop(front);
        else
        {
            isDesktopShown = false;
            Perform(action, corner);
        }
    }

    private static bool IsButtonHeld() =>
        new[] { VK_LBUTTON, VK_RBUTTON, VK_MBUTTON }.Any(vk => (InputSender.GetAsyncKeyState(vk) & 0x8000) != 0);

    /// A game, video or presentation has the screen: Windows says so, the window in front covers the
    /// corner's whole screen without being maximized, or the pointer is hidden or held in a part of
    /// the screens, as games do. The shell's own full-screen windows don't count.
    private static bool IsFullScreenAppInFront(POINT corner)
    {
        var app = ForegroundApp();
        if (app is not null && ShellApps.Contains(app)) return false;
        if (SHQueryUserNotificationState(out var state) == 0 && state is QUNS_BUSY or QUNS_RUNNING_D3D_FULL_SCREEN or QUNS_PRESENTATION_MODE)
            return true;
        if (IsPointerCaptured()) return true;
        var front = GetForegroundWindow();
        if (front == 0 || IsZoomed(front) || InputHooks.IsOwnWindowInFront || !GetWindowRect(front, out var window)) return false;
        var info = new MONITORINFO { cbSize = Marshal.SizeOf<MONITORINFO>() };
        if (!GetMonitorInfo(MonitorFromPoint(corner, MONITOR_DEFAULTTONEAREST), ref info)) return false;
        var screen = info.rcMonitor;
        return window.Left <= screen.Left && window.Top <= screen.Top && window.Right >= screen.Right && window.Bottom >= screen.Bottom;
    }

    /// The pointer is hidden, or kept inside part of the screens.
    private static bool IsPointerCaptured()
    {
        var cursor = new CURSORINFO { cbSize = Marshal.SizeOf<CURSORINFO>() };
        if (GetCursorInfo(ref cursor) && cursor.flags == 0) return true;
        if (!GetClipCursor(out var clip)) return false;
        var (left, top) = (GetSystemMetrics(SM_XVIRTUALSCREEN), GetSystemMetrics(SM_YVIRTUALSCREEN));
        var (width, height) = (GetSystemMetrics(SM_CXVIRTUALSCREEN), GetSystemMetrics(SM_CYVIRTUALSCREEN));
        return clip.Left > left || clip.Top > top || clip.Right < left + width || clip.Bottom < top + height;
    }

    private const int SM_XVIRTUALSCREEN = 76, SM_YVIRTUALSCREEN = 77, SM_CXVIRTUALSCREEN = 78, SM_CYVIRTUALSCREEN = 79;

    [StructLayout(LayoutKind.Sequential)]
    private struct CURSORINFO { public int cbSize; public uint flags; public nint hCursor; public POINT ptScreenPos; }

    [LibraryImport("user32")] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool GetCursorInfo(ref CURSORINFO info);
    [LibraryImport("user32")] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool GetClipCursor(out RECT rect);
    [LibraryImport("user32")] private static partial int GetSystemMetrics(int index);
    [LibraryImport("user32")] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool IsZoomed(nint hwnd);

    /// Start, Search and Notification Center open from the corner's own taskbar, on its screen;
    /// the shortcuts would open them on the main screen.
    private void Perform(HotCornerAction action, POINT corner)
    {
        switch (action)
        {
            case HotCornerAction.TaskView: SystemActions.Perform(SystemAction.TaskView, log); break;
            case HotCornerAction.StartMenu: _ = Task.Run(() => PressOrChord(corner, TaskbarButtons.Start, Win)); break;
            case HotCornerAction.Search: _ = Task.Run(() => OpenSearch(corner)); break;
            case HotCornerAction.NotificationCenter: _ = Task.Run(() => PressOrChord(corner, TaskbarButtons.Clock, Win, VkN)); break;
            case HotCornerAction.QuickSettings: InputSender.Chord(Win, VkA); break;
            case HotCornerAction.Widgets: InputSender.Chord(Win, VkW); break;
            case HotCornerAction.SleepDisplay: SystemActions.Perform(SystemAction.SleepDisplay, log); break;
            case HotCornerAction.LockScreen: SystemActions.Perform(SystemAction.LockScreen, log); break;
        }
    }

    /// Minimizes every window, then brings them back. Not Win+D: it toggles, and opening Task View
    /// over the desktop it showed leaves it thinking the desktop is still shown, so a push did
    /// nothing. A window opened since the desktop showed means the next push hides it again.
    ///
    /// Win+M shows the desktop, but the windows come back here rather than through Win+Shift+M:
    /// Explorer's way back (Win+D's too) makes the window it restores right behind an
    /// always-on-top one always on top as well, so a normal window ended up stuck over everything.
    private void ToggleDesktop(string front)
    {
        if (isDesktopShown && (front.Length == 0 || DesktopClasses.Contains(front)))
        {
            RestoreDesktop();
            isDesktopShown = false;
        }
        else
        {
            desktopWindows = WindowsInSight();
            InputSender.Chord(Win, VkM);
            isDesktopShown = true;
        }
    }

    /// The windows Win+M minimizes, front-most first: shown, not minimized, on this desktop, in
    /// the taskbar's sense (no owner, not a tool window) and with a minimize button.
    private static List<nint> WindowsInSight()
    {
        var windows = new List<nint>();
        WindowNative.EnumWindows((hwnd, _) =>
        {
            var style = GetWindowLongPtr(hwnd, GWL_STYLE);
            var exStyle = GetWindowLongPtr(hwnd, GWL_EXSTYLE);
            if (IsWindowVisible(hwnd) && !IsIconic(hwnd) && (style & WS_MINIMIZEBOX) != 0 && (exStyle & WS_EX_TOOLWINDOW) == 0
                && WindowNative.GetWindow(hwnd, WindowNative.GW_OWNER) == 0 && !IsCloaked(hwnd))
                windows.Add(hwnd);
            return true;
        }, 0);
        return windows;
    }

    private static bool IsCloaked(nint hwnd) =>
        WindowNative.DwmGetWindowAttribute(hwnd, WindowNative.DWMWA_CLOAKED, out int cloak, sizeof(int)) == 0 && cloak != 0;

    /// Brings back, from the back, the windows the desktop took away that are still minimized, so
    /// they end up in the order they were in and the front one active.
    private void RestoreDesktop()
    {
        for (var i = desktopWindows.Count - 1; i >= 0; i--)
        {
            var hwnd = desktopWindows[i];
            if (WindowNative.IsWindow(hwnd) && IsIconic(hwnd)) ShowWindowAsync(hwnd, SW_RESTORE);
        }
        desktopWindows = [];
    }

    private void PressOrChord(POINT corner, string button, params int[] chord)
    {
        if (TaskbarButtons.Press(corner, button)) return;
        log.Add(Title, $"no {button} on that screen's taskbar: using the shortcut");
        InputSender.Chord(chord);
    }

    /// Search has no button of its own on every taskbar, so Start opens on the corner's screen and
    /// Win+S turns it into Search there. With Start or Search already open, Win+S switches or closes.
    private void OpenSearch(POINT corner)
    {
        if (!IsStartInFront() && TaskbarButtons.Press(corner, TaskbarButtons.Start))
        {
            var deadline = Environment.TickCount64 + StartOpenMilliseconds;
            while (!IsStartInFront() && Environment.TickCount64 < deadline) Thread.Sleep(StartPollMilliseconds);
            if (!IsStartInFront())
            {
                log.Add(Title, "Start didn't open on that screen: not searching");
                return;
            }
        }
        InputSender.Chord(Win, VkS);
    }

    private static bool IsStartInFront() => ForegroundApp() is { } app && StartApps.Contains(app);

    private static string ActionTitle(HotCornerAction action) => action switch
    {
        HotCornerAction.ShowDesktop => SystemActions.Title(SystemAction.ShowDesktop),
        HotCornerAction.TaskView => SystemActions.Title(SystemAction.TaskView),
        HotCornerAction.StartMenu => SystemActions.Title(SystemAction.StartMenu),
        HotCornerAction.Search => SystemActions.Title(SystemAction.Search),
        HotCornerAction.NotificationCenter => T("Notification Center"),
        HotCornerAction.QuickSettings => T("Quick Settings"),
        HotCornerAction.Widgets => T("Widgets"),
        HotCornerAction.SleepDisplay => SystemActions.Title(SystemAction.SleepDisplay),
        HotCornerAction.LockScreen => SystemActions.Title(SystemAction.LockScreen),
        _ => T("Nothing"),
    };

    public UIElement BuildPane()
    {
        var pane = new Pane();
        pane.UtilityHeader(this, T("Push the pointer into a corner of the screen to show the desktop, open Task View and more. Push it again to go back."));

        pane.Section(T("Corners"));
        pane.Toggle(T("Separate for each display"), settings.SeparatesDisplays,
            T("Give each display its own corners: choose a display, then set what its corners do.")).HeaderIcon = new FontIcon { Glyph = "" };

        // The display whose corners the rows below show, while each display has its own.
        var displays = new List<Display>();
        string? selected = null;
        var displayBox = new ComboBox { MinWidth = 180 };
        var displayCard = pane.Card(T("Display"), displayBox, T("The corners below are this display's. Picking one outlines it for a moment."));
        var rows = new List<Action>();
        void SyncRows() { foreach (var sync in rows) sync(); }
        var isLoading = false;
        void LoadDisplays()
        {
            isLoading = true;
            displays = Displays.All(refresh: true);
            displayBox.Items.Clear();
            foreach (var display in displays)
                displayBox.Items.Add(display.IsMain ? T("%@ · Main display", display.Name) : display.Name);
            var index = displays.FindIndex(d => d.Id == selected);
            if (index < 0) index = Math.Max(0, displays.FindIndex(d => d.IsMain));
            displayBox.SelectedIndex = displays.Count > 0 ? index : -1;
            selected = displays.Count > 0 ? displays[index].Id : null;
            isLoading = false;
            SyncRows();
        }
        displayBox.SelectionChanged += (_, _) =>
        {
            if (isLoading || displayBox.SelectedIndex < 0) return;
            selected = displays[displayBox.SelectedIndex].Id;
            SyncRows();
            DisplayHighlight.Show(displays[displayBox.SelectedIndex]);
        };
        void ShowDisplays()
        {
            displayCard.Visibility = settings.SeparatesDisplays.Value ? Visibility.Visible : Visibility.Collapsed;
            if (settings.SeparatesDisplays.Value) LoadDisplays();
            else SyncRows();
        }
        settings.SeparatesDisplays.Changed += () =>
        {
            ShowDisplays();
            // Turned on: show which display the rows are for.
            if (settings.SeparatesDisplays.Value && displays.Find(d => d.Id == selected) is { Id: not null } shown)
                DisplayHighlight.Show(shown);
        };
        settings.PerDisplay.Changed += SyncRows;
        // Screens may have changed since the pane was last shown.
        pane.Root.Loaded += (_, _) => ShowDisplays();
        ShowDisplays();

        var options = Enum.GetValues<HotCornerAction>().ToArray();
        foreach (var (corner, title) in new[]
        {
            (Corner.TopLeft, T("Top Left")),
            (Corner.TopRight, T("Top Right")),
            (Corner.BottomLeft, T("Bottom Left")),
            (Corner.BottomRight, T("Bottom Right")),
        })
        {
            var row = new CornerSetting(settings, corner, () => settings.SeparatesDisplays.Value ? selected : null);
            var box = new ComboBox { MinWidth = 180 };
            foreach (var option in options) box.Items.Add(ActionTitle(option));
            var isSyncing = false;
            void Sync()
            {
                isSyncing = true;
                box.SelectedIndex = Array.IndexOf(options, row.Value);
                isSyncing = false;
            }
            box.SelectionChanged += (_, _) => { if (!isSyncing && box.SelectedIndex >= 0) row.Value = options[box.SelectedIndex]; };
            settings.For(corner).Changed += Sync;
            rows.Add(Sync);
            Sync();
            pane.Card(title, box, null, row).HeaderIcon = CornerIcon(corner);
        }
        pane.Note(T("Only corners where the pointer stops count: one shared with another screen doesn't. Dragging into a corner does nothing, so Window Snapping's corners keep working."));

        pane.Section(T("Behavior"));
        pane.Slider(T("Delay"), settings.Delay, 0, HotCornersSettings.MaximumDelay, HotCornersSettings.DelayStep,
            value => value <= 0 ? T("None") : T("%lld ms", (long)Math.Round(value)),
            T("How long the pointer rests in a corner before the action runs. A short delay keeps a quick move to a maximized window's close button from opening Task View."));
        pane.Toggle(T("Off in full-screen apps"), settings.IgnoresFullScreen, T("Games, videos and presentations shown full screen, and games that hide or hold the pointer, ignore the corners."));

        pane.ResetButton(settings.Reset);
        return pane.Root;
    }

    /// One corner of the display picked in the pane, or of every display while they share them.
    private sealed class CornerSetting(HotCornersSettings settings, Corner corner, Func<string?> display) : ISetting
    {
        public HotCornerAction Value
        {
            get => settings.CornersOf(display())[corner];
            set
            {
                if (display() is { } id) settings.Set(id, corner, value);
                else settings.For(corner).Value = value;
            }
        }

        public bool IsDefault => Value == HotCornerAction.Nothing;
        public void Reset() => Value = HotCornerAction.Nothing;
        public event Action? Changed { add { } remove { } }
    }

    /// A screen with its corner marked, as a vector icon in the text colour.
    private static PathIcon CornerIcon(Corner corner)
    {
        var mark = corner switch
        {
            Corner.TopLeft => "M1.5,3.5h6l-6,4.5z",
            Corner.TopRight => "M14.5,3.5h-6l6,4.5z",
            Corner.BottomLeft => "M1.5,12.5h6l-6,-4.5z",
            _ => "M14.5,12.5h-6l6,-4.5z",
        };
        return (PathIcon)XamlReader.Load(
            "<PathIcon xmlns='http://schemas.microsoft.com/winfx/2006/xaml/presentation' "
            + $"Data='F0 M0,2H16V14H0Z M1.5,3.5V12.5H14.5V3.5Z {mark}'/>");
    }

    [LibraryImport("shell32")] private static partial int SHQueryUserNotificationState(out int state);
    [LibraryImport("user32")] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool ShowWindowAsync(nint hwnd, int command);
    private const int SW_RESTORE = 9;
    private const long WS_MINIMIZEBOX = 0x20000;
}
