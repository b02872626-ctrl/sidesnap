# Sidesnap release notes

The newest version goes on top. `./publish.sh` reads the first `## <version>`
heading and its `- ` bullet points; they appear in the update window.

## 1.0.10
- Scroll snap now works when you drag the area with a trackpad. Before, it stopped after one screen with "the page jumped too far to line up".

## 1.0.9
- Scroll snap no longer stops with "the page jumped too far to line up": it waits for the screen to settle before it starts.
- Screenshots on the shelf can be clicked and dragged anywhere on the card while it slides out under the pointer. Before, its left edge didn't respond.

## 1.0.8
- Scroll snap works in apps that are slow to redraw while scrolling, like Dia and Telegram. Before, it could stop after one screen.
- When Scroll snap stops on its own, the note saying why now stays on screen.

## 1.0.7
- A new installer window: open the download and drag Sidesnap into Applications, as the window shows. From there it keeps itself up to date.

## 1.0.6
- Scroll snap (⌥⇧L, or Scroll Snap in the menu): drag over a page or list that scrolls, and Sidesnap scrolls it for you and stitches one long screenshot. Click or press Esc to stop early.
- Scroll snap asks for the Accessibility permission the first time you use it, so it can scroll the area you picked. Nothing else needs it.

## 1.0.5
- With a second display to the right, the edge tab now docks on the screen whose right edge is free, so its hidden card no longer peeks onto the other display. It moves by itself when you plug in, remove or rearrange displays.

## 1.0.4
- One Text tool (T), like Shottr: click for a label, or drag for a label with a rounded speech-bubble tail pointing at what you dragged from. It replaces the Speech bubble tool.
- Labels no longer jump or change size when you start or stop typing, and they grow smoothly as you type.
- Drag a pointer's round tip to aim it somewhere else. Moving the label leaves the tip where it was.
- Draw or type past the edge of a screenshot and the picture grows to fit, filled with the color along its edge.

## 1.0.3
- Capture shortcuts now work while Sidesnap's menu is open, and the menu shows up in the screenshot.
- An on/off switch at the top of the menu. Off turns off the shortcuts and the edge tab until you switch it back on.

## 1.0.2
- The screen freezes the moment you press a capture shortcut, so open menus and popups stay put while you select.
- Copying in the editor (⌘C, ⇧⌘C or the Copy button) now closes it.
- New editor tool: drag over part of a screenshot to copy just the text in that area (O).
- The edge tab no longer pops out while you're selecting a screenshot.
- A Select button in the stack lets you pick several screenshots and remove them at once.

## 1.0.1
- Fixed the edge tab popping back out by itself after you clicked somewhere else.

## 1.0
- Capture an area (⌥⇧S, Space switches to a window) or the whole screen (⌥S). Every shot is copied and kept on a shelf at the right edge of your screen.
- Hover the edge to see recent shots; drag them into any app, search the text inside them, or copy text and QR codes straight from the screen (⌥⇧T).
- Edit with arrows, boxes, text, speech bubbles, blur, highlights and numbered steps. Marks stay changeable.
- Everything stays on your Mac. The only thing Sidesnap fetches is its update feed, and you can turn that off.
