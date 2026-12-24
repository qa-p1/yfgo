# Prompt

Give your agent this zip and an empty GitHub repository called `yfgo`, and paste this. Nothing else is needed.

---

> Build **yfgo**, "your fav go": a free, private map app that is as easy and as smart as Google Maps and Apple Maps, works
> without internet in regions of any size, and does more than both. It runs on Android, iOS, Windows, macOS and Linux.
>
> **Start like this.** If the files of the starter pack are not in the repository yet, unpack the zip and put everything that is
> inside its `yfgo` folder at the root of the repository, commit and push. Everything you need is in it. All decisions are made,
> also the colour and the icon, so begin at once and ask nothing.
>
> **Deliver everything in one go.** The result is a **draft GitHub release `v1.0.0`** in this repository with all the work
> done: every one of the 272 features in `docs/features.md`, every screen, and an installable build for all five systems. Do
> not split it into smaller releases, do not leave a feature for a next version, and do not stop to ask whether to continue.
> I will open the draft release, install it and use it.
>
> **What matters most, in this order:**
>
> 1. **Usable.** Anybody who has used Google Maps or Apple Maps finds their way at once. Search, a place, directions and
>    guidance are perfect before anything else is good.
> 2. **Smart.** Somebody in Delhi who types "park" gets parks around them, never one in another country. The rules are in
>    `docs/spec.md` and each has a test.
> 3. **Smooth and quick.** The numbers in `docs/spec.md` are measured in every build. A slower build fails.
> 4. **Deep.** After three weeks people still find something new, and none of it is ever in the way of the first three.
>
> **Read in this order before writing code:** `AGENTS.md`, `docs/spec.md`, `docs/features.md`, `docs/architecture.md`,
> `docs/sources.md`, `docs/design.md`, `docs/plan.md`, `docs/findings.md`. Then run the prototype
> (`python3 -m http.server -d prototype/source`, open the page) and use it like a person would, on its phone and its
> computer view, and look at every picture in `prototype/screens/`. That is how the app must look and feel.
>
> **Then work through `docs/plan.md` from F1 to R4.** For each task: write its tests first, build it, run all checks in
> `AGENTS.md`, commit, tick its box and the boxes of its features in `docs/features.md`, and add an entry in `docs/progress/`.
> Keep the file names and interfaces exactly as written, because later tasks use them. `reference/` holds working, tested
> code for the four hardest parts: begin with it. If you can run helpers, do group F yourself first, then give each helper
> one group at a time, on its own branch, with only that group's folders to edit, and merge each group when its checks pass.
>
> **The sheet over the map is one widget.** It is finished and tested in `reference/sheet`. Every map page uses it. It
> follows the finger, always rests whole, and never hides its field behind the keyboard. Keep its tests and add to them.
>
> **Look at what you build.** Make pictures of every screen with the test helper and compare them with the prototype side by
> side. Fix every difference you can see. Then use the app for the ten everyday jobs in `docs/spec.md` and count the taps.
>
> **Go further where you can.** If you see a way to make a feature smarter, faster or nicer than it is written, inside the
> rules of `AGENTS.md`, do it, and write it in `docs/progress/`.
>
> **No device at hand?** Use the Windows, macOS and Linux machines of GitHub Actions to build and test on those systems. For
> what needs a real phone, car or watch, finish the code, test the rest, and write the exact check in `docs/device-tests.md`.
> Keep going.
>
> **Something in the plan does not work?** Write what you saw in `docs/findings.md`, use the closest way that does work within
> the rules in `AGENTS.md`, and keep going.
>
> **You are finished when** every box in `docs/plan.md` and `docs/features.md` is ticked, all checks and builds are green on
> the same commit, no page has a dead button or placeholder, and the draft release `v1.0.0` has every file attached. Then
> send me the link to the draft release, what is in it, and the list from `docs/device-tests.md`.

---

If the agent stops before that, paste:

> Read `AGENTS.md` and `docs/progress/`, then continue `docs/plan.md` from the first unticked box. Keep going until the draft
> release `v1.0.0` is ready with everything in it.
