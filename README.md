# uni-erp (AIECCE rebuild, MERN)

MongoDB + Express + React (Vite, TypeScript) + Node.

## Run locally

Backend (`uni-erp-backend`):

```
npm install
cp .env.example .env     # set JWT_SECRET and MONGO_URI
npm run seed             # dev accounts: admin / center1001 (see src/seed.js)
npm run dev              # http://localhost:5000
```

Frontend (`uni-erp-frontend`):

```
npm install
npm run dev              # http://localhost:5173, /api is proxied to :5000
```

## Settings (Miscellaneous)

Course Type, Course Details, Subject Details, User Role, Financial year, State, City, Menu and Sub Menu are all editable in the app.
Run `npm run seed` after pulling to load the default states, financial years, menus and roles (existing settings are kept).
A role's *base role* decides what the API allows; its *menus* decide what shows in the sidebar.

## User levels and permissions

Access is role based and enforced by the server on every request (the sidebar and buttons only mirror it).
Run `npm run seed` after pulling to create the six levels and one test login for each:

| Level | Sees | Can do (summary) |
| --- | --- | --- |
| Super Admin | all centers | everything, including users and settings |
| Admin | all centers | everything except managing users and settings |
| Normal User | all centers | register and edit students, review exam forms, print admit and ID cards, view marks and results |
| Guest User | all centers | view only |
| Center Admin | own center | register, edit and deactivate students, fill exam forms, print admit and ID cards, view invoices |
| Center Staff | own center | register and edit students, fill exam forms, print admit and ID cards |

- Roles are edited in Miscellaneous > User Role: tick permissions per role, or add your own levels.
- A role limited to its own center can never be given head-office permissions, and nobody can give a role (or a user) more access than they hold themselves.
- `npm run seed` prints a random password for each new test login once. Delete the test logins before real use.
- `npm run rbac-selftest` calls every endpoint as each level and checks it is allowed or blocked as the permissions say.

## Marks, certificates and student results

- **Marks (Mark Information):** enter a roll number and the exam schedule; the screen loads the course's subjects for that student's part
  (Theory and Practical papers with their maximum marks), shows the Part 1 total for Part 2 students, and saves all subjects together.
  Totals and the division update as you type. Subjects, types and maximum marks are set in Miscellaneous > Subject Details; a course with
  no subjects set up cannot have marks entered.
- **Results:** Division I is 60% and above, II is 45% and above, III is 33% and above (as printed on the stationery). A student qualifies when
  theory and practical are each at least 33%. A result with a missing paper is "incomplete": it counts the missing paper as zero, never shows
  a division, and blocks printing until the marks are completed. Courses with several parts get a combined final result from the total of all parts.
- **Certificates and mark statements:** print on pre-printed stationery (only the blanks are printed; use "Move right/down" to line up
  your paper) or on plain A4 with the full design. Put `seal.png` and `uaf.png` in `uni-erp-frontend/public/branding/` to show your logos.
- **Student result page:** `/result` needs no login. Students enter their roll number and a picture captcha and see their mark statement
  while a published result is inside its dates. Lookups are rate limited per address. Roll numbers are guessable, so set
  `RESULT_REQUIRE_DOB=true` in `uni-erp-backend/.env` to also ask for the date of birth (dd/mm/yyyy).

## Hosting on a Windows server

See [deploy/windows/README.md](deploy/windows/README.md): one script installs everything and runs the site with HTTPS.

## Importing the old database (MySQL dump)

```
cd uni-erp-backend
npm run seed                                   # once: creates the roles and settings the import needs
npm run import-sql -- path/to/dump.sql         # dry run: reports what would be imported, writes nothing
npm run import-sql -- path/to/dump.sql --apply # imports into the database in MONGO_URI
```

- Add `--replace` to import again; it removes only records that came from an earlier import.
- It stops if the database already holds students or exams entered in the app.
- Passwords from the old data are never imported. Each user gets a new random password, written to
  `import-output/new-passwords.csv` (git-ignored). Hand them out, then delete the file.
- `import-output/needs-attention.csv` lists students that would not pass today's entry rules (for example a mobile number
  that is not 10 digits). They are imported as they are so nothing is lost; fix them as you go.
- Enrollment numbers are imported exactly as they are and are never changed. `import-output/duplicate-enrollments.csv` lists
  numbers that two students shared in the old data; both students keep the number (when adding an exam form for one of
  them, the app asks which student is meant).
- If the database was imported with an older version that renumbered those students, run `npm run restore-enroll-nos`
  (dry run) and then `npm run restore-enroll-nos -- --apply` to give them back their original numbers.
- Never commit the `.sql` file or `import-output/`; both contain personal data (they are git-ignored).
- `npm run import-selftest -- path/to/dump.sql` checks the whole import against an in-memory fake database.

## What exists

- Login (`POST /api/auth/login`, JWT) with two roles: `admin` (head office) and `center` (scoped to its own center).
- Dashboard tiles and analytics counters (`GET /api/dashboard`).
- Student Registration: list by session with search and pagination, create, update, soft delete (`/api/students`).
- Center Details: list and admin CRUD (`/api/centers`).
- Models for courses, course types and marks.

## Not built yet

Registration form UI, Employee Details, Fill Exam Form, Mark Information UI, Certificate / ID Card / Admit Card printing, Publish Result, Book Allocated, Stock Details, Change Password UI, and the Miscellaneous master-data screens.

## Print templates

Head office uploads a full-page image under **Miscellaneous > Print Templates** for the certificate, mark statement, admit card or ID card. A template can be limited to one session and/or one course; the most specific match is used when printing (session + course, then course, then session, then all). With no template, the built-in design is used. After pulling this change run `npm run seed` once in `uni-erp-backend` so the new Miscellaneous screen appears in the sidebar.

Run `npm run seed-templates` (backend) once to load the supplied 2019-20 to 2025-26 certificate and mark statement stationery as templates (one-year and two-year versions). Student photos from the old system are linked with `npm run import-photos -- <folder>` (see the comments at the top of `src/import/photos.js`).
