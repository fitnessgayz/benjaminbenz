"""Render the captioned client calendar and workout logging walkthrough.

Run from this directory with the bundled Pillow Python and then encode the
rendered slides with encode-calendar-logging-tutorial.swift. The screens are
illustrations based on the current client UI, using sample workout data.
"""

from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

OUT = Path(__file__).with_name("calendar-logging-slides")
OUT.mkdir(exist_ok=True)
W, H = 720, 1280
BG = "#0E1012"
CARD = "#24272D"
CARD2 = "#191D22"
LINE = "#454951"
WHITE = "#F8F8F6"
MUTED = "#B8BDC3"
GOLD = "#FFD400"
BLUE = "#58A8F1"
INK = "#0D1012"
FONT = "/System/Library/Fonts/SFNS.ttf"


def font(size):
    return ImageFont.truetype(FONT, size)


def text(draw, xy, value, size=23, color=WHITE, width=None, spacing=5):
    x, y = xy
    if width:
        words = value.split()
        lines, line = [], ""
        for word in words:
            trial = (line + " " + word).strip()
            if line and draw.textlength(trial, font=font(size)) > width:
                lines.append(line)
                line = word
            else:
                line = trial
        if line:
            lines.append(line)
    else:
        lines = value.split("\n")
    for line in lines:
        draw.text((x, y), line, font=font(size), fill=color)
        y += size + spacing
    return y


def box(draw, xy, fill=CARD, outline=LINE, radius=19, stroke=2):
    draw.rounded_rectangle(xy, radius=radius, fill=fill, outline=outline, width=stroke)


def pill(draw, xy, value, fill=GOLD, fg=INK, size=22):
    box(draw, xy, fill=fill, outline=fill, radius=16)
    x1, y1, x2, y2 = xy
    length = draw.textlength(value, font=font(size))
    text(draw, (x1 + (x2 - x1 - length) / 2, y1 + (y2 - y1 - size) / 2 - 3), value, size, fg)


def ring(draw, xy, strength=1):
    x1, y1, x2, y2 = xy
    for offset, alpha in [(8, 45), (4, 95), (0, 255)]:
        color = (255, 212, 0, int(alpha * strength))
        # Draw on RGBA overlay for soft pulse.
        draw.ellipse((x1-offset, y1-offset, x2+offset, y2+offset), outline=color, width=3)


def base(number, title, caption, nav="Workouts"):
    im = Image.new("RGB", (W, H), BG)
    d = ImageDraw.Draw(im)
    text(d, (42, 36), "FITNESS WITH BENJAMIN", 18, GOLD)
    text(d, (42, 78), title, 39, GOLD, 640)
    box(d, (23, 155, 697, 1083), CARD2, LINE, 34)
    d.rounded_rectangle((28, 160, 692, 1078), radius=30, fill=BG)
    text(d, (54, 184), "‹", 35, MUTED)
    text(d, (160, 193), nav, 25, WHITE)
    box(d, (37, 990, 683, 1066), CARD, LINE, 34)
    labels = ["Home", "Workouts", "Logs", "Progress", "Community", "Settings"]
    for i, label in enumerate(labels):
        cx = 89 + i * 107
        selected = label == nav
        d.ellipse((cx-15, 1006, cx+15, 1036), outline=BLUE if selected else MUTED, width=3)
        length = d.textlength(label, font=font(12))
        text(d, (cx-length/2, 1041), label, 12, BLUE if selected else MUTED)
    text(d, (42, 1110), f"{number:02d}  /  09", 18, BLUE)
    text(d, (42, 1150), caption, 24, WHITE, 635, 6)
    return im, d


def calendar(d, y, logs=False, selected=8):
    box(d, (52, y, 668, y+467), CARD, LINE, 20)
    text(d, (80, y+24), "‹", 29, BLUE)
    text(d, (265, y+30), "October 2026", 24, WHITE)
    text(d, (618, y+24), "›", 29, BLUE)
    for i, day in enumerate(["M", "T", "W", "T", "F", "S", "S"]):
        text(d, (104+i*79, y+90), day, 18, MUTED)
    start = 3
    for day in range(1, 32):
        slot = start + day - 1
        row, col = divmod(slot, 7)
        cx, cy = 111+col*79, y+152+row*52
        active = day in ([5, 8, 11, 14] if logs else [8, 10, 13])
        if logs and active:
            d.ellipse((cx-20, cy-18, cx+20, cy+22), fill=GOLD)
        elif day == selected:
            box(d, (cx-25, cy-21, cx+26, cy+28), GOLD, GOLD, 8)
        text(d, (cx-(d.textlength(str(day), font=font(18))/2), cy-11), str(day), 18,
             INK if ((logs and active) or day == selected) else WHITE)
        if not logs and active and day != selected:
            d.ellipse((cx-3, cy+19, cx+3, cy+25), fill=GOLD)
    if logs:
        d.ellipse((80, y+418, 91, y+429), fill=GOLD)
        text(d, (104, y+411), "Filled date = saved workout log", 17, MUTED)
    else:
        text(d, (78, y+415), "Dot = planned or completed workout", 17, MUTED)


def save(im, i):
    im.save(OUT / f"slide-{i:02d}.png", optimize=True)


# 1. Start from the six-tab workout library.
im, d = base(1, "Plan your next workout", "Open Workouts, then tap Workout calendar. The Gym search is now at the bottom of this screen.")
text(d, (58, 246), "Choose Your Workout", 33, GOLD)
box(d, (53, 315, 667, 435), CARD, GOLD, 20, 4)
text(d, (77, 338), "▢  Workout calendar", 27, WHITE)
text(d, (77, 384), "Plan sessions from your coach or saved workouts.", 16, MUTED)
for y, name, subtitle in [(459, "Trainer Prescribed Workouts", "Your coach's plan"),
                          (582, "Log Custom Workout", "Build and log your own workout"),
                          (705, "Generate Workout", "Today or a weekly plan")]:
    box(d, (53, y, 667, y+104))
    text(d, (76, y+18), name, 23)
    text(d, (76, y+59), subtitle, 17, MUTED)
box(d, (53, 838, 667, 951))
text(d, (76, 860), "Find a Gym", 23)
text(d, (76, 899), "Search nearby gyms and hotel gyms", 17, MUTED)
save(im, 1)

# 2. Select a day in the workout calendar.
im, d = base(2, "Choose a calendar date", "Pick the day you want to train. Tap Add workout to this day.")
text(d, (59, 251), "Workout calendar", 30, WHITE)
calendar(d, 315)
text(d, (68, 800), "Thursday, October 8, 2026", 24)
pill(d, (54, 863, 666, 935), "+  Add workout to this day", size=24)
save(im, 2)

# 3. Choose a workout source.
im, d = base(3, "Choose what to schedule", "Choose a coach workout, a saved weekly program, or a saved single workout.")
text(d, (59, 249), "Choose workout", 30, WHITE)
for y, heading, item in [(315, "COACH ASSIGNED", "Upper Body Strength"),
                         (493, "SAVED WEEKLY PROGRAMS", "Schedule full week · 3-day strength"),
                         (671, "SAVED SINGLE WORKOUTS", "Full Body Circuit")]:
    box(d, (54, y, 666, y+151))
    text(d, (79, y+19), heading, 17, BLUE)
    text(d, (79, y+71), item, 22, WHITE, 535)
    text(d, (625, y+68), "›", 27, BLUE)
save(im, 3)

# 4. Open a planned card.
im, d = base(4, "Open your planned session", "A planned workout appears on the chosen date. Tap it when you are ready to begin.")
text(d, (59, 251), "Workout calendar", 30, WHITE)
calendar(d, 305)
text(d, (68, 783), "Thursday, October 8, 2026", 24)
box(d, (54, 832, 666, 948), CARD, GOLD, 20, 4)
text(d, (80, 851), "Upper Body Strength", 23)
text(d, (80, 894), "Coach assigned · Planned", 17, MUTED)
text(d, (625, 863), "›", 29, GOLD)
save(im, 4)

# 5. Enter results and log a round.
im, d = base(5, "Enter weight and reps", "Add results for each move. Tap Log Round for a superset or circuit; straight sets use Log Set.")
text(d, (59, 249), "Log Custom Workout", 29, WHITE)
box(d, (54, 310, 666, 932), CARD, LINE, 20)
text(d, (77, 330), "Round 1", 31)
for y, code, name, weight, reps in [(402, "A1", "Shoulder press", "35", "10"),
                                      (630, "A2", "Goblet squat", "50", "12")]:
    text(d, (80, y), code, 20, BLUE)
    text(d, (138, y), name, 22)
    text(d, (78, y+60), "WEIGHT", 16, MUTED)
    text(d, (385, y+60), "REPS", 16, MUTED)
    box(d, (76, y+94, 341, y+167), "#142B25", LINE, 13)
    box(d, (359, y+94, 644, y+167), "#142B25", LINE, 13)
    text(d, (182, y+107), weight, 30)
    text(d, (487, y+107), reps, 30)
pill(d, (77, 851, 643, 919), "LOG ROUND 1", size=24)
save(im, 5)

# 6. Follow the highlighted next round.
im, d = base(6, "Follow the next round", "After logging, the gold outline moves to the next round, set, or exercise.")
text(d, (59, 249), "Log Custom Workout", 29, WHITE)
box(d, (54, 310, 666, 452), CARD, LINE, 19)
text(d, (78, 331), "Round 1", 28)
text(d, (78, 393), "✓  ROUND 1 LOGGED", 19, GOLD)
box(d, (54, 481, 666, 931), CARD, GOLD, 20, 5)
text(d, (77, 505), "Round 2", 31)
text(d, (77, 573), "A1   Shoulder press", 23)
text(d, (77, 616), "Previous: 35 lb × 10 reps", 18, MUTED)
text(d, (77, 686), "A2   Goblet squat", 23)
text(d, (77, 729), "Previous: 50 lb × 12 reps", 18, MUTED)
pill(d, (76, 839, 644, 907), "LOG ROUND 2", size=24)
save(im, 6)

# 7. Finish the workout.
im, d = base(7, "Finish the workout", "Autosave keeps a draft. Tap Save & finish workout to mark the session complete.")
text(d, (59, 250), "Active workout", 29, WHITE)
box(d, (54, 314, 666, 487))
text(d, (80, 344), "Upper Body Strength", 27)
text(d, (80, 397), "4 exercises · 12 logged sets", 19, MUTED)
box(d, (54, 516, 666, 687))
text(d, (80, 547), "Workout summary", 25)
text(d, (80, 600), "Duration   46 min", 20, MUTED)
text(d, (80, 635), "Volume     8,420 lb", 20, MUTED)
pill(d, (54, 827, 666, 914), "SAVE & FINISH WORKOUT", size=22)
save(im, 7)

# 8. Filter saved logs with the new calendar.
im, d = base(8, "Find it in Saved logs", "Open Logs. Gold circles mark dates with saved sessions; tap a date to see that day's workouts.", nav="Logs")
text(d, (58, 250), "Saved logs", 39, GOLD)
calendar(d, 323, logs=True)
box(d, (54, 818, 666, 956))
text(d, (78, 840), "Past workouts", 17, MUTED)
text(d, (78, 885), "Upper Body Strength  ·  Oct 8", 22)
save(im, 8)

# 9. Correct a saved set from its log.
im, d = base(9, "Correct a saved set", "Open the saved workout and tap Edit set if a weight, rep count, or effort value needs correcting.", nav="Logs")
text(d, (58, 250), "Upper Body Strength", 28, WHITE)
box(d, (54, 318, 666, 818))
text(d, (78, 347), "Shoulder press", 26)
text(d, (78, 407), "Set 1", 21, MUTED)
text(d, (78, 451), "35 lb  ×  10 reps", 26)
box(d, (76, 521, 644, 589), CARD2, GOLD, 12, 3)
text(d, (104, 537), "✎  Edit set 1", 22, GOLD)
text(d, (78, 645), "Set 2", 21, MUTED)
text(d, (78, 691), "35 lb  ×  10 reps", 26)
text(d, (78, 754), "✎  Edit set 2", 21, BLUE)
save(im, 9)

print(f"Rendered 9 slides in {OUT}")
