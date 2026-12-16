# Couples app: product spec

A private app for two people, for personal use. Every feature is unlocked for both.

It is modelled on what Lovio publicly describes (store listings, website, release notes, December 2026). Lovio doesn't publish a screen map or detailed rules, so anything marked **✱** is a proposed design choice rather than confirmed Lovio behaviour.

## 1. Core ideas

- Two people pair once, and everything syncs between them.
- It works across iPhone and Android, together or long distance.
- The home screen widgets are the main way partners "feel" each other.
- A daily question and a shared streak give a reason to come back.

## 2. Navigation ✱

| Tab | Contains |
|---|---|
| Home | Days together, streak, Daily Spark, partner status, note, next plan, game strip |
| Draw | Canvas, love notes, saved drawings |
| Games | Quiz packs (played as "Talk" in the Lovio model) and the arcade boards |
| Plans | Date ideas, plans, bucket list, memories |
| Profile | Partner, widgets, settings, account |

## 3. Onboarding and pairing

### Welcome ✱
- Short introduction, with "Start" and "I have an invite code".
- You can explore before creating an account. Signing in is required to pair.

### Sign in ✱
- Email, Apple or Google.

### Profile setup ✱
- Name, photo, anniversary date.

### Pair
- Show your 6-character invite code and a share link.
- Or enter your partner's code.
- Progress made before pairing counts toward the streak.
- Days together and streak appear as soon as you connect.

## 4. Home

- Days together counter.
- Us Streak flame.
- Today's Daily Spark card, with whose turn it is.
- Partner's online, offline or last seen status.
- Arcade section.
- Latest love note and doodle ✱
- Next plan countdown ✱
- Seasonal card, such as the advent calendar.
- Pull down to refresh.

## 5. Daily Spark and Us Streak

### Daily Spark
- One new question a day, the same for both.
- Each answers in their own time. Answers stay hidden until both have answered.
- After the reveal you can discuss it.
- "Remind partner" button.
- Countdown to the next question.
- Past questions and answers ✱

### Us Streak
- A daily streak shared by the couple.
- Any shared action keeps it going.
- A missed day can be restored. ✱ Limit: one restore a month.

## 6. Drawing and love notes

### Canvas
- Draw together live on the same canvas.
- Brushes: marker, watercolor, chalk, crayon.
- Full colour choice.
- Zoom for fine detail.
- Add a photo as the background.
- Add emojis.
- Send the result to your partner's widget.
- Save drawings.
- Eraser, undo, redo, clear ✱
- Several pen sizes ✱ (a user request)

### Saved drawings ✱
- Gallery of sent and received drawings: view, save, resend, delete.

### Love notes
- Short text note that appears on your partner's widget.
- Notification when a note or drawing arrives.
- Note history ✱

## 7. Talk (quizzes)

### Quiz library
- Would You Rather
- Never Have I Ever
- Green Flag or Red Flag
- Who's More Likely To
- Ick or Nah
- Guess My Answer
- How Much Would It Take? (put a price on a challenge)
- Rank It (drag four things into order)
- Worth It or Not? (decide together)

Packs range from light and flirty to deep, plus holiday packs.

### Playing a pack
- Both answer separately, then compare results.
- Swipe decks and card stacks, depending on the quiz type.

### Lists
- Three tabs: **Your turn**, **Answered**, **Discussion**.

### Discussion
- Private chat about a question, with text and images.

## 8. Arcade

Eight games for two, playable live or by taking turns. Lovio publishes the names and modes, not the rules, so every rule below is **✱**.

| Game | Mode | Proposed rules ✱ |
|---|---|---|
| Pairfall | Co-op | Take turns placing falling pairs and clear matches together |
| 2048 | Co-op | Shared board, alternate moves |
| Block Bloom | Co-op | Alternate placing blocks and clear full rows or columns |
| Charades | Co-op | One draws or acts a prompt, the other guesses |
| Four in a Row | Versus | First to line up four wins |
| Sling Puck | Versus | Flick all your pucks through the gap first |
| Crushwords | Versus | Make words from shared letters for points |
| Find the Match | Versus | Flip cards and collect the most pairs |

Each game also needs ✱: invite screen, game board, result screen, rematch, running score.

## 9. Date ideas and plans

### Date ideas
- Ideas based on your city and chosen dates, including nearby places and events.
- **Long distance mode** for things to do from anywhere.
- Each partner swipes separately. Ideas you both like become matches.
- Add a match to the calendar or bucket list.

### Plans
- Dates, trips, movies and anything else to do together.
- Add your own, with date and time.
- Shared calendar with countdowns.
- Edit, cancel, mark as done ✱

### Bucket list
- Shared wishlist of things to try.
- Optional date on each item.
- Seasonal list, such as 12 winter things to do, plus your own.

## 10. Memories

- Shared scrapbook of dates and moments.
- Each entry has photos, title, date and notes.
- View photos full size.
- Import photos from cloud storage.
- Timeline view, edit and delete ✱
- Several photos per entry ✱ (a user request)

## 11. Widgets

| Widget | Shows |
|---|---|
| Canvas | Partner's latest drawing |
| Love Notes | Partner's latest note |
| Memories | A favourite or latest photo |
| Days Together | Day count with both faces or a photo, celebrating days 100, 365 and 1,000 |
| Days Together (lock screen) | Compact day count |
| Live Distance | How far apart you are, on a small map |
| Us Streak | Current streak |
| Plans Countdown | Time until the next plan |
| Mega | Any mix of the above in one widget |

- Several sizes.
- Custom fonts, colours, backgrounds and your own photos.
- A drawing widget can't be drawn on directly. Drawing happens in the app.

### Widget Studio
- Start from a template or a blank canvas.
- Add photos, days together, distance, notes, text and stickers.
- Preview and save.

### Widget setup help ✱
- Step-by-step instructions for iPhone and Android.

## 12. Long distance

- Live distance.
- Online and last seen status.
- Live drawing and games.
- Long distance date ideas.
- Turn-based options, so you don't both need to be online.

## 13. Seasonal content

- **Advent calendar:** from 1 December, open one door a day together, with a mini quiz, date idea, game challenge or small gesture.
- Holiday quiz packs.
- Seasonal bucket list.
- Seasonal look, such as snowfall and an ice-blue streak flame.
- Valentine's Day specials.

## 14. Profile and settings

- Your profile and your partner's.
- Anniversary date.
- Notifications ✱
- Location sharing on or off ✱
- Language: English, French, German, Korean, Spanish.
- Unlink partner ✱
- Delete account.
- Help and feedback.
- Update available notice.

## 15. Technical notes ✱

- **Needs a backend:** accounts, pairing, sync, live drawing and games, photo storage, push notifications.
- **Widgets:** iOS and Android limit refresh timing, so updates can lag. Show the last content and refresh when the app opens.
- **Privacy:** only the two paired accounts can read their data. Location is opt-in and only the latest position is kept.
- **Date ideas:** Lovio uses an AI service plus web search. A hand-written list is enough to begin with.
- **Content:** write your own questions, packs and artwork.

## 16. Suggested build order ✱

1. Sign in, pairing, Home
2. Canvas, love notes, Canvas widget
3. Daily Spark, streak, notifications
4. Days Together and Memories
5. Quizzes and discussions
6. Date ideas, plans, bucket list
7. Remaining widgets and Widget Studio
8. Arcade, one game at a time
9. Seasonal content and languages

## 17. Design

### Direction
Black and white interface. Colour comes from the couple: their photos, doodles and two personal accents. No cream.

### Neutrals

| Step | Hex | Step | Hex |
|---|---|---|---|
| 0 | `#FFFFFF` | 500 | `#6E6E77` |
| 50 | `#F6F6F7` | 600 | `#515159` |
| 100 | `#EDEDEF` | 700 | `#38383F` |
| 200 | `#DEDEE2` | 800 | `#232327` |
| 300 | `#C4C4CA` | 900 | `#161619` |
| 400 | `#9A9AA3` | 950 | `#0C0C0E` |

### Accents

| Colour | Use | Tint | Base | Deep (text) | Dark mode |
|---|---|---|---|---|---|
| Cobalt | Partner A | `#E5EBFF` | `#2F55F5` | `#1B37B0` | `#7D97FF` |
| Tangerine | Partner B | `#FFEADF` | `#FF6A2B` | `#A83A08` | `#FF8A55` |
| Citron | Streak only | `#FBF6C9` | `#F2DC1D` | `#6B6000` | `#F7E54A` |
| Green | Online, done | `#DDF5E8` | `#14995A` | `#0B6239` | `#3FCB87` |
| Red | Delete, errors | `#FDE3E5` | `#D92D43` | `#97162A` | `#FF6B7D` |

### Theme roles

| Role | Light | Dark |
|---|---|---|
| Background | 0 | 950 |
| Card | 50 | 900 |
| Divider | 100 | 800 |
| Main text | 900 | 50 |
| Secondary text | 500 | 400 |
| Main button | 900 fill, 0 text | 50 fill, 950 text |

### Colour rules
- Buttons, text and navigation stay black and white.
- Cobalt and tangerine mark who did something: notes, doodles, answers, game pieces.
- On cobalt use white text. In dark mode, use 950 text on the lighter cobalt.
- On tangerine and citron use dark text (900).
- Never rely on colour alone. Add the partner's name or photo.

### Typography
Both fonts are from Fontshare. Check the licence file included with each download.

- **Cabinet Grotesk:** headings, day counter, daily question.
- **Switzer:** body, buttons, labels, navigation.

| Style ✱ | Font | Size / line | Weight |
|---|---|---|---|
| Counter | Cabinet Grotesk | 56 / 60 | 800 |
| Title | Cabinet Grotesk | 28 / 34 | 700 |
| Question | Cabinet Grotesk | 22 / 28 | 700 |
| Body | Switzer | 16 / 24 | 400 |
| Button | Switzer | 16 / 20 | 600 |
| Label | Switzer | 13 / 18 | 500 |
| Tab | Switzer | 12 / 16 | 500 |

### Shape and spacing ✱
- Spacing steps: 4, 8, 12, 16, 24, 32, 48.
- Corner radius: 12 for inputs, 20 for cards, full for buttons.
- Screen side margin: 24.
- Minimum touch target: 48.
- Separate surfaces with shade, not heavy shadows.
