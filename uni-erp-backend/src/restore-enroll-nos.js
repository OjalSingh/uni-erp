// Gives back the original enrollment number to students whose number an earlier import replaced
// (the earlier import renumbered the second student of every pair that shared a number, keeping the old one in legacyEnrollNo).
// Usage:
//   node src/restore-enroll-nos.js           dry run: lists what would change, writes nothing
//   node src/restore-enroll-nos.js --apply   restores the numbers and switches to the new enrollment number index
require("dotenv").config();
const mongoose = require("mongoose");
const connectDB = require("./config/db");
const Student = require("./models/Student");

(async () => {
  const apply = process.argv.includes("--apply");
  await connectDB();
  const col = Student.collection;

  const renamed = await col.find({ legacyEnrollNo: { $exists: true } }).project({ enrollNo: 1, legacyEnrollNo: 1, legacyId: 1, name: 1 }).toArray();
  console.log(`${renamed.length} students had their enrollment number changed by the import.`);
  for (const s of renamed) console.log(`  ${s.name}: ${s.enrollNo} -> ${s.legacyEnrollNo}`);
  const missingId = renamed.filter((s) => s.legacyId === undefined);
  if (missingId.length) console.log(`${missingId.length} of them have no old-system id and will be skipped.`);

  if (!apply) {
    console.log("\nDry run only: nothing was changed. Add --apply to restore the numbers.");
    await mongoose.disconnect();
    return;
  }

  // The old index allowed only one student per number; it has to go before shared numbers can come back
  const indexes = await col.indexes();
  if (indexes.some((i) => i.name === "enrollNo_1")) {
    await col.dropIndex("enrollNo_1");
    console.log("Dropped the old enrollNo index.");
  }

  let restored = 0;
  for (const s of renamed) {
    if (s.legacyId === undefined) continue;
    await col.updateOne({ _id: s._id }, { $set: { enrollNo: s.legacyEnrollNo, sharedEnrollNo: s.legacyId }, $unset: { legacyEnrollNo: "" } });
    restored++;
  }
  await col.createIndex({ enrollNo: 1, sharedEnrollNo: 1 }, { unique: true });
  console.log(`Restored ${restored} enrollment numbers. New registrations still get unique numbers.`);
  await mongoose.disconnect();
})().catch(async (e) => {
  console.error(e.message || e);
  await mongoose.disconnect().catch(() => {});
  process.exit(1);
});
