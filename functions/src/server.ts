import express, {Request, Response} from "express";
import {timingSafeEqual} from "crypto";
import {FieldPath, getFirestore} from "firebase-admin/firestore";
import {getMessaging} from "firebase-admin/messaging";
import type {
  HttpsFunction,
  Request as FirebaseRequest,
} from "firebase-functions/v2/https";
import * as functions from "./index";
import {
  expandNotificationDeliveries,
  recoverNotificationDeliveries,
} from "./billing_notifications";

declare module "express-serve-static-core" {
  interface Request {
    rawBody?: Buffer;
  }
}

type HostedFunction = HttpsFunction & {
  run?: (event: {scheduleTime: string}) => void | Promise<void>;
};

/**
 * Checks whether a Firebase export has HTTP trigger metadata.
 * @param {unknown} value Export to inspect
 * @return {boolean} Whether the export is an HTTP-triggered function
 */
function isHostedFunction(value: unknown): value is HostedFunction {
  return (
    typeof value === "function" &&
    "__endpoint" in value &&
    typeof value.__endpoint === "object" &&
    value.__endpoint !== null
  );
}

/**
 * Retries notification outbox records missed by the Firestore listener.
 * @return {Promise<void>} Resolves after pending records are expanded
 */
async function expandPendingNotificationOutbox(): Promise<void> {
  const pendingQuery = db
    .collection("notificationDeliveries")
    .where("status", "==", "pending")
    .orderBy(FieldPath.documentId());
  let snapshot = await pendingQuery.limit(100).get();

  while (!snapshot.empty) {
    for (const delivery of snapshot.docs) {
      await expandNotificationDeliveries(db, delivery.id);
    }
    if (snapshot.size < 100) return;

    const lastDocument = snapshot.docs[snapshot.docs.length - 1];
    snapshot = await pendingQuery.startAfter(lastDocument).limit(100).get();
  }
}

const db = getFirestore();
const app = express();
app.set("trust proxy", true);
app.get("/", (_req, res) => {
  res.send("ok");
});

const jsonBody = express.json({
  limit: "1mb",
  verify: (req, _res, body) => {
    Object.assign(req, {rawBody: body});
  },
});
const rawBodyParser = express.raw({type: () => true, limit: "10mb"});

// Mount every function according to the trigger type Firebase gave it.
for (const [name, exported] of Object.entries(functions)) {
  if (!isHostedFunction(exported)) continue;
  const endpoint = exported.__endpoint;

  if (endpoint.callableTrigger) {
    app.all(`/${name}`, jsonBody, (req, res) => {
      if (!Buffer.isBuffer(req.rawBody)) {
        res.sendStatus(400);
        return;
      }
      const firebaseRequest: FirebaseRequest = Object.assign(req, {
        rawBody: req.rawBody,
      });
      return exported(firebaseRequest, res);
    });
  } else if (endpoint.httpsTrigger) {
    // Upload handlers expect the file bytes in req.rawBody.
    app.all(`/${name}`, rawBodyParser, (req, res) => {
      const body: unknown = req.body;
      if (!Buffer.isBuffer(body)) {
        res.sendStatus(400);
        return;
      }
      const rawRequest = Object.assign(req, {rawBody: body});
      return exported(rawRequest, res);
    });
  } else if (endpoint.scheduleTrigger) {
    const run = exported.run?.bind(exported);
    if (typeof run !== "function") {
      throw new Error(`Scheduled function ${name} has no run handler.`);
    }
    app.post(`/cron/${name}`, async (req: Request, res: Response) => {
      const given = Buffer.from(req.get("x-cron-secret") ?? "");
      const expected = Buffer.from(process.env.CRON_SECRET ?? "");
      if (!expected.length || given.length !== expected.length ||
          !timingSafeEqual(given, expected)) {
        res.sendStatus(401);
        return;
      }
      try {
        if (name === "recoverNotificationDeliveries") {
          await expandPendingNotificationOutbox();
        }
        await run({scheduleTime: new Date().toISOString()});
        res.send("done");
      } catch (error) {
        console.error(`${name} failed`, error);
        res.sendStatus(500);
      }
    });
  }
}

// Replaces the two onDocumentCreated triggers.
db.collection("notificationDeliveries")
  .where("status", "==", "pending")
  .onSnapshot(async (snapshot) => {
    const added = snapshot.docChanges().filter((c) => c.type === "added");
    if (!added.length) return;
    try {
      for (const change of added) {
        await expandNotificationDeliveries(db, change.doc.id);
      }
      await recoverNotificationDeliveries(
        db, (message) => getMessaging().send(message));
    } catch (error) {
      console.error("Notification delivery failed", error);
    }
  }, (error) => console.error("Notification listener stopped", error));

app.listen(Number(process.env.PORT) || 3000, () => console.log("Rently up"));
