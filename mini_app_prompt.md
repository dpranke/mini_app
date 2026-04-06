You are a Macintosh desktop developer and I want you to write a very
simple desktop app with the following requirements:

1. It should be written in Objective-C
1. It should be buildable from the command line using a Makefile.
1. It should use as little of the Mac SDKs as possible, because the
   eventual goal is to translate this into CGo-free Go code.
1. It should open a single window of 816x1056 pixels containing a
   single bitmapped Canvas that the app can draw into.
1. It should draw a text string in 16pt Menlo centered in the window.
   If no command line args are given to customize the output, it should
   write "This is the minimal Mac app."
1. It should record the current time as close to the start of the
   application as possible (as the first line of main() or the Obj-C
   equivalent).
1. It should track per-application state and per-window state somewhere.
   The per-application state should include the startup time and an
   array/list/vector/whatever of open windows. The per-window state
   should include whether the window is focused, the current size of
   the window, and the time at which it first drew the text string
   onto the screen; that time should be measured as close to the actual
   render as possible.
1. It should respond to keyboard, mouse, and window events, and when an
   event is received it should log the details of the event to stdout.
1. It should respond to window resizing events by resizing the window
   and redrawing the text string in the center.
1. It should handle switching between windows and tracking focus
   correctly.
1. It should have two menus in the menu bar.
1. The first menu should be titled "MiniApp" and have two menu items.
   1. The first menu item should be titled "About MiniApp", and when selected
      should open a new, small window that contains a canvas with a
      centered text string saying "Mini App 1.0".
   1. The second menu item should be titled "Quit" and, when selected should
      quit the application. That menu item should also be triggerable by
      the cmd+Q keyboard shortcut.
1. The second menu should be titled "File" and have two menu items.
   1. The first menu item should be titled "New Window", respond to the
      cmd+N keyboard shortcut, and open a new window that acts as described
      above.
   1. The second menu item should be title "Close Window", respond to the
      cmd+W keyboard shortcut, and close the currently focused window if
      there is one.
1. It should implement enough of the NSAccessibility protocols to be
   able to return a custom accessibility tree and to be able to respond
   to actions, log them, and return dummy data as appropriate.
1. If the environment variable `STARTUP` is set, it should be set to
   a floating point number of seconds since the UNIX epoch (1/1/1970).
   The app should read that value, and instead of writing "This is the
   minimal Mac app" onto the canvas, should write on three centered lines:
   1. that timestamp (formatted as ISO-8601 including microseconds)
   2. the timestamp recorded at startup and the delta between those two
      (using the same format)
   3. the timestamp recorded at render time and the delta between the
      STARTUP value and it (also using the same format).
   These values should also be printed to stdout on three consecutive lines.
1. If the environment variable `BENCHMARK` is set to "quit", then as
   soon as the app is sure the window has been shown on screen and the
   strings have been displayed, it should:
   1. Automatically close the window and exit the application event loop
      (as if `Quit` was triggered).
   2. Record the current time at the last possible moment prior to exiting
      the app and print that to stdout as a fourth line.
   3. And exit.
1. It should accept a single optional command line argument `-g` or `--geometry`
   that takes two integers joined with an "x" that indicate the width and
   height of the window to use instead of the default, e.g. "800x600".