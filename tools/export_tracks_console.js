// Export your saved track designs as JSON for the Godot prototype.
//
// How to use (nothing is installed and the web app is not changed):
//   1. Open https://rc-track-sim.vercel.app in Chrome/Edge and sign in.
//   2. Press F12, open the Console tab, paste this whole file and press Enter.
//   3. A file "rc-tracks.json" downloads with every track you own. Load it in
//      the Godot app with O (or pass --track=path), PgUp/PgDn to switch track.
//
// It reads your own sign-in token from the page (the Firebase SDK keeps it in
// IndexedDB) and asks Firestore for trackDesigns where ownerId is you, using
// the same access rules as the web app. Nothing is sent anywhere else.
(async () => {
  const PROJECT = "rc-track-sim-2519";
  const user = await new Promise((resolve, reject) => {
    const open = indexedDB.open("firebaseLocalStorageDb");
    open.onerror = () => reject(open.error);
    open.onsuccess = () => {
      const db = open.result;
      const read = db.transaction("firebaseLocalStorage", "readonly").objectStore("firebaseLocalStorage").getAll();
      read.onerror = () => reject(read.error);
      read.onsuccess = () => {
        const entry = read.result.find((row) => row && row.value && row.value.stsTokenManager);
        resolve(entry ? entry.value : null);
      };
    };
  });
  if (!user) throw new Error("Not signed in on this page: sign in to the designer first.");
  if (user.stsTokenManager.expirationTime < Date.now() + 60_000) {
    throw new Error("Your sign-in token has expired: reload the page (it refreshes on load) and run this again.");
  }
  const response = await fetch(
    `https://firestore.googleapis.com/v1/projects/${PROJECT}/databases/(default)/documents:runQuery`,
    {
      method: "POST",
      headers: { Authorization: `Bearer ${user.stsTokenManager.accessToken}`, "Content-Type": "application/json" },
      body: JSON.stringify({
        structuredQuery: {
          from: [{ collectionId: "trackDesigns" }],
          where: { fieldFilter: { field: { fieldPath: "ownerId" }, op: "EQUAL", value: { stringValue: user.uid } } },
        },
      }),
    }
  );
  if (!response.ok) throw new Error(`Firestore said ${response.status}: ${await response.text()}`);
  const rows = (await response.json()).filter((row) => row.document);
  const blob = new Blob([JSON.stringify(rows, null, 1)], { type: "application/json" });
  const link = document.createElement("a");
  link.href = URL.createObjectURL(blob);
  link.download = "rc-tracks.json";
  link.click();
  console.log(`Exported ${rows.length} track(s):`, rows.map((row) => row.document.fields?.name?.stringValue));
})().catch((error) => console.error(error));
