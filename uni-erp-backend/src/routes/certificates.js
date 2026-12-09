const express = require("express");
const Mark = require("../models/Mark");
const ResultPublish = require("../models/ResultPublish");
const { requireAuth, requirePermission, centerScope } = require("../middleware/auth");
const { escapeRegex } = require("../lib/util");
const { summarise, combine } = require("../lib/result");
const { loadPartOne } = require("../lib/partOne");
const { expectedMap, expectedFor } = require("../lib/subjects");
const Student = require("../models/Student");
const Center = require("../models/Center");
const { Course } = require("../models/Course");
const mongoose = require("mongoose");

const router = express.Router();
router.use(requireAuth, requirePermission("certificates:print"));

// Only schedules whose results have been published can have certificates printed
router.get("/schedules", async (_req, res) => {
  const rows = await ResultPublish.find({ published: true }).sort({ publishId: -1 }).populate("schedule", "examId examTerm year session formStart formEnd");
  res.json(rows.map((r) => r.schedule));
});

// Centers and courses that have marks in a schedule, so the screen only offers choices that will print something
router.get("/filters", async (req, res) => {
  const { schedule } = req.query;
  if (!schedule) return res.status(400).json({ message: "Choose an exam schedule" });
  const scope = centerScope(req);
  const pipeline = [
    { $match: { schedule: new mongoose.Types.ObjectId(schedule) } },
    { $lookup: { from: "students", localField: "student", foreignField: "_id", as: "s" } },
    { $unwind: "$s" },
    ...(scope.center ? [{ $match: { "s.center": new mongoose.Types.ObjectId(String(scope.center)) } }] : []),
    { $group: { _id: { center: "$s.center", course: "$course" }, students: { $addToSet: "$student" } } },
    { $project: { center: "$_id.center", course: "$_id.course", students: { $size: "$students" } } },
  ];
  const rows = await Mark.aggregate(pipeline);
  const centers = await Center.find({ _id: { $in: [...new Set(rows.map((r) => String(r.center)))] } }).select("code name").sort({ code: 1 });
  const courses = await Course.find({ _id: { $in: [...new Set(rows.map((r) => String(r.course)))] } }).select("name parts durationYears").sort({ name: 1 });
  res.json({
    centers: centers.map((c) => ({ _id: c._id, code: c.code, name: c.name, students: rows.filter((r) => String(r.center) === String(c._id)).reduce((n, r) => n + r.students, 0) })),
    courses: courses.map((c) => ({ _id: c._id, name: c.name })),
    // which courses each center has, so choosing a center can narrow the course list
    byCenter: rows.map((r) => ({ center: r.center, course: r.course, students: r.students })),
  });
});

// Certificates for one schedule, optionally for one center (franchise) and/or one course
router.get("/", async (req, res) => {
  const { schedule, search = "", center, course } = req.query;
  if (!schedule) return res.status(400).json({ message: "Choose an exam schedule" });
  if (!(await ResultPublish.exists({ schedule, published: true }))) {
    return res.status(400).json({ message: "Results for this schedule have not been published" });
  }
  const filter = { schedule };
  if (course) filter.course = course;
  const studentFilter = { ...centerScope(req) };
  if (center) {
    // a center login stays inside its own center whatever is asked for
    if (studentFilter.center && String(studentFilter.center) !== String(center)) return res.json([]);
    studentFilter.center = center;
  }
  const and = [];
  if (search) {
    const rx = new RegExp(escapeRegex(search), "i");
    const ids = await Student.find({ ...studentFilter, $or: [{ name: rx }, { enrollNo: rx }] }).select("_id");
    and.push({ $or: [{ rollNo: rx }, { student: { $in: ids.map((s) => s._id) } }] });
  }
  if (studentFilter.center) {
    const ids = await Student.find(studentFilter).select("_id");
    and.push({ student: { $in: ids.map((s) => s._id) } });
  }
  if (and.length) filter.$and = and;
  // A whole center can be a few hundred students, so a center or course choice lifts the cap
  const limit = center || course ? 1000 : 200;
  const rows = await Mark.find(filter).sort({ course: 1, rollNo: 1 }).limit(limit)
    .populate({ path: "student", select: "enrollNo name fatherName gender image center", populate: { path: "center", select: "code name" } })
    .populate({ path: "course", select: "name parts durationYears courseType", populate: { path: "courseType", select: "name" } })
    .populate("schedule", "examId examTerm year session");
  const earlier = await loadPartOne(rows.filter((m) => m.part > 1).map((m) => m.student._id));
  const exp = await expectedMap(rows);
  res.json(rows.map((m) => {
    const result = summarise(m.subjectMarks, expectedFor(exp, m));
    return { ...m.toJSON(), result, final: m.part > 1 ? combine(result, earlier.get(String(m.student._id))) : null, partOne: m.part > 1 ? earlier.get(String(m.student._id)) || null : null };
  }));
});

module.exports = router;
