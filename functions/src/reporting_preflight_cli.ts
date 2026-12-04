/* eslint-disable require-jsdoc */
import {applicationDefault, initializeApp} from "firebase-admin/app";
import {
  FieldPath,
  Firestore,
  getFirestore,
} from "firebase-admin/firestore";
import {
  PreflightDocument,
  ReportingPreflightStore,
  runReportingDataPreflight,
} from "./reporting_preflight.js";

class FirestoreReportingPreflightStore implements ReportingPreflightStore {
  /**
   * @param {Firestore} firestore Read-only Firestore client
   */
  constructor(private readonly firestore: Firestore) {}

  /**
   * Reads one document-ID-ordered page without report filter fields.
   * @param {string} collectionPath Collection or subcollection path
   * @param {string | undefined} afterDocumentId Cursor document ID.
   *   Undefined on the first page.
   * @param {number} pageSize Maximum documents to read
   * @return {Promise<PreflightDocument[]>} Documents in this page
   */
  async listPage(
    collectionPath: string,
    afterDocumentId: string | undefined,
    pageSize: number
  ): Promise<PreflightDocument[]> {
    let query = this.firestore.collection(collectionPath)
      .orderBy(FieldPath.documentId(), "asc")
      .limit(pageSize);
    if (afterDocumentId !== undefined) {
      query = query.startAfter(afterDocumentId);
    }
    const snapshot = await query.get();
    return snapshot.docs.map((document) => ({
      id: document.id,
      data: document.data(),
    }));
  }

  /**
   * Reads linked records in bounded getAll batches.
   * @param {Array<string>} documentPaths Document paths to read
   * @return {Map} Read results
   */
  async getMany(
    documentPaths: readonly string[]
  ): Promise<Map<string, PreflightDocument | undefined>> {
    const results = new Map<string, PreflightDocument | undefined>();
    for (let offset = 0; offset < documentPaths.length; offset += 100) {
      const batch = documentPaths.slice(offset, offset + 100);
      const references = batch.map((path) => this.firestore.doc(path));
      const snapshots = await this.firestore.getAll(...references);
      for (let index = 0; index < snapshots.length; index += 1) {
        const snapshot = snapshots[index];
        results.set(
          batch[index],
          snapshot.exists ?
            {id: snapshot.id, data: snapshot.data() ?? {}} : undefined
        );
      }
    }
    return results;
  }
}

interface CliOptions {
  projectId: string;
  batchSize: number;
  help: boolean;
}

function parseArguments(args: string[]): CliOptions {
  let projectId: string | undefined;
  let batchSize = 100;
  let help = false;
  for (let index = 0; index < args.length; index += 1) {
    const argument = args[index];
    if (argument === "--help" || argument === "-h") {
      help = true;
      continue;
    }
    const [option, inlineValue] = argument.split("=", 2);
    if (option === "--project") {
      projectId = inlineValue ?? args[++index];
    } else if (option === "--batch-size") {
      const value = inlineValue ?? args[++index];
      batchSize = Number(value);
    } else {
      throw new Error(`Unknown option: ${argument}`);
    }
  }
  if (!help && (!projectId || projectId.trim().length === 0)) {
    throw new Error("--project is required; no default project is used.");
  }
  if (!Number.isInteger(batchSize) || batchSize < 1 || batchSize > 200) {
    throw new Error("--batch-size must be between 1 and 200.");
  }
  return {projectId: projectId ?? "", batchSize, help};
}

async function main(): Promise<void> {
  const options = parseArguments(process.argv.slice(2));
  if (options.help) {
    process.stdout.write(
      "Usage: node lib/reporting_preflight_cli.js " +
      "--project <firebase-project-id> [--batch-size 1..200]\n"
    );
    return;
  }

  initializeApp({
    credential: applicationDefault(),
    projectId: options.projectId,
  });
  const store = new FirestoreReportingPreflightStore(getFirestore());
  const summary = await runReportingDataPreflight(store, {
    batchSize: options.batchSize,
    onFinding: (finding) => {
      process.stdout.write(`${JSON.stringify({
        type: "finding",
        ...finding,
      })}\n`);
    },
  });
  process.stdout.write(`${JSON.stringify({type: "summary", ...summary})}\n`);
  if (summary.findings > 0) process.exitCode = 2;
}

main().catch((error: unknown) => {
  const message = error instanceof Error ? error.message : String(error);
  process.stderr.write(`Reporting preflight failed: ${message}\n`);
  process.exitCode = 1;
});
