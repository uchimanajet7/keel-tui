# Scrolling

Run from this directory in a terminal emulator, using the same SwiftPM workflow as
the other examples:

```sh
swift run
```

The left pane opens on the harbor walk. The list on the right visits 60 different stops across 12 walks, from Ferry landing to Lighthouse steps. The quay sign spells **Café** with an acute accent on the final **é**. The sample stores that letter as `e` followed by a combining acute accent. Farther along the canal, 桜橋 is labeled Cherry Bridge.

![Harbor walking notes beside the list of stops, with Ferry landing marked across the row and Copy text in the footer](screenshot.png)

Try **Tide clock** in the right-hand list. One click selects the stop and moves the `›` and highlight to its row. Double-click the row to open **Stop details**. Tide clock is stop 3 of 5 on the Harbor walk. Press **Esc** or click **Close details** to return to the same row and scroll position. The table (`2`) supports the same gesture in either column.

To **copy part of the text**, click **Copy text** or press `c`, drag over the letters you want, and press **Cmd+C**. The terminal highlights your range. Press **Esc** to resume browsing at the same position. This also works in the table, the routes modal, stop details, and Help.

Press `2` for a table of stops by walk and a modal with each route in walking order. Press `1` to return. `Tab` selects the input pane. Click a colored footer action or its shortcut. Help (`?`) lists the mouse and keyboard controls.

All four components share `TerminalScrollbar(gutter: .stable, contentSpacing: 1)`.
Press `s` to switch between spacing **1** and **0** without editing source. The
footer shows the current setting. The library default remains 0; 1 is chosen here
to demonstrate separation. At 1, long text and selection backgrounds stop before
a blank column, followed by the bar. At 0 they can meet the bar. The pane areas
stay fixed while text and modal content rewrap at the new content width. When
there is enough room, the modal's natural outer width also includes the reserved
spacing; it remains bounded by its pane area.

| Input | Expected result |
| --- | --- |
| Before any input | Both overflowing panes show a scrollbar and a down arrow, including the unfocused list. Complete sentences do not hide the presence of more content. |
| Click text or modal content | Focus that pane. The focus label and pane border identify where keys go next. |
| Click Help or press ? | Open the help screen. Its wheel and scrollbar browse help. Click Close help or press Esc to return with the previous focus and selection. |
| 1 / 2 or the matching footer button | Show Text/List or Table/Modal. Positions and selections are retained. |
| s or Toggle spacing | Compare content spacing 0/1 in both panes. The gap stays blank, without selection inversion or old text. |
| Wheel over either body | Each vertical wheel report moves that viewport by one row within its limits. During a fast gesture the screen shows the latest position, including a change of direction. Keyboard focus and the selected record stay in place. |
| Click an arrow or the track | Move one row or one viewport in the indicated direction. The spacing column stays inactive. |
| Drag a thumb | Move that viewport while holding the original grab point, including outside the bar. Release to end the drag. |
| Click a list row or table cell | Select that item and focus its pane. The fixed table header and gaps have no item action. |
| Double-click a row, or press Enter with the list or table focused | Open the stop's name, walk, position on the route, and walking notes. Esc or Close details returns to the selected row. |
| Copy text or c | Pause mouse reporting. The row band disappears and the terminal can select a range of letters. Cmd+C copies the range. Esc restores the previous view, focus and selected item. |
| Tab | Switch the input pane. Scrollbars remain visible in both panes. |
| Up/Down or j/k | Move text/modal by a display row; move list/table selection and reveal that item. |
| Page Up/Page Down | Move by the current body height. On the list/table this moves selection; the table header is excluded. |
| Home/End | Reach the first/last text/modal viewport or selected list/table item. |
| u/d | Browse one page without moving list/table selection. |
| g/G | Browse to the start/end without moving list/table selection. |
| Resize the terminal | Rewrap text at the final content width, clamp offsets, and use the new viewport height for the next page movement. |
| Quit, q, Ctrl-C, Ctrl-D | Return to the shell. The normal screen returns first. KeelTUI keeps input echo off for up to 150 ms to discard wheel input still in transit. Input arriving after that interval can reach the next shell command. |

At the beginning only the down arrow is present; at the end only the up arrow is
present. In the middle both are present. The thumb indicates position and visible
proportion. Resize large enough to fit all items: the bar disappears while its
column and selected spacing remain reserved. The table header stays fixed and
aligned with its body. At 40 columns, Copy text sits above the footer so both view buttons, Help, and Quit still fit. Resize down to very small dimensions: spacing shrinks first,
drawing stays inside each pane, and empty content frames show no invented rows.

Run `swift run`, press `s` twice, then `Tab` and `End` to select Lighthouse steps
at the bottom. Press `2`, `Tab` to select the table, and
`End`, `s` to compare its selected row and fixed header. Press `Tab`, `Home`, then
`Page Down` to scroll the modal; use `s` again to compare wrapping. Press `q` to exit.

From the repository root, `swift run --package-path Examples/Scrolling` starts the sample.
`swift test --package-path Examples/Scrolling` checks wheel bursts, direction changes, clicks immediately after scrolling, opening and closing stop details, and switching between browsing and terminal text selection.
`swift test` runs the library's range, geometry, snapshot and terminal input checks.
