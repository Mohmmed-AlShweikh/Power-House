const {initializeApp} = require("firebase-admin/app");
const {getFirestore} = require("firebase-admin/firestore");
const {onCall, HttpsError} = require("firebase-functions/v2/https");
const {logger} = require("firebase-functions");
const {claim, unlink} = require("./subscription");

initializeApp();

const genericError = "تعذّر إتمام العملية. تحقق من البيانات وحاول لاحقًا.";

function callable(operation) {
  return onCall(async ({auth, data}) => {
    if (!auth?.token.email_verified || typeof auth.token.email !== "string" ||
        /@(powershare\.app|id\.generatorportal\.app)$/i.test(auth.token.email)) {
      throw new HttpsError("failed-precondition", genericError);
    }
    try {
      if ((await operation(getFirestore(), auth, data)).ok) return {ok: true};
    } catch (error) {
      logger.error("Subscription operation failed", {code: error.code});
    }
    throw new HttpsError("failed-precondition", genericError);
  });
}

exports.claimSubscription = callable((db, auth, data) =>
  claim(db, auth.uid, auth.token.email, data));
exports.unlinkSubscription = callable((db, auth, data) =>
  unlink(db, auth.uid, data?.subscriberId));
