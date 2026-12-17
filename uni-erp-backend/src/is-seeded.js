// Prints how many user accounts the database holds (0 means it has never been seeded). Used by the Windows setup script.
require("dotenv").config();
const mongoose = require("mongoose");

mongoose
  .connect(process.env.MONGO_URI)
  .then(async () => {
    console.log(await mongoose.connection.db.collection("users").countDocuments());
    await mongoose.disconnect();
  })
  .catch((e) => {
    console.error(e.message);
    process.exit(1);
  });
