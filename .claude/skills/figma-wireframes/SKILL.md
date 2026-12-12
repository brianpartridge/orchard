---
name: figma-wireframes
description: How the designer draws low-fidelity Orchard wireframes in Figma through Figma's remote MCP server and hands them to Brian for review. Load when an epic is in Design.
---

# Figma wireframes

Wireframes answer "is this the right flow?" They are not visual design. Keep them grey, plain and quick to change.

## Where

- File: "Orchard Wireframes" in the Orchard team project. One page per feature, named `<NNNN> <Feature>` after the spec number.
- Never edit another page. The page called "Kit" holds the shared frame and component setup; copy from it, do not change it.
- Writing to the canvas needs Figma's remote MCP server (its write tool is `use_figma`). If the write tools are missing, the client is connected to the desktop server instead; stop and say so on the epic.

## How to draw

- One frame per screen state, at the iPhone size that matches the pinned simulator model.
- Greys only, the system font, SF Symbol names written as labels, real-looking sample content in Brian's vocabulary.
- For each screen draw the states that matter: empty, typical, long content, error, and permission denied when relevant. Add one frame at the largest accessibility text size for the main screen, and one at a Mac window size when the applet runs on the Mac.
- Lay frames left to right in flow order. Number them and connect them with arrows labelled with the user action.
- Under each frame, write its deep link (`orchard://<id>/...`) and any open question.

## Limits

Read calls count against a daily limit on the Professional plan (about 200 a day). Plan the drawing, write in batches, and avoid re-reading the whole file.

## Hand-off

1. Export a screenshot of each frame.
2. Comment on the epic: the Figma page link, the screenshots in flow order, and at most five questions.
3. Set status to Design review and add `needs:brian`.
4. Brian replies in Figma comments or on the issue. Revise, reply to each comment, and post fresh screenshots. Brian approves by adding `approved:design`.
