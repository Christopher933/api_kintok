const express = require("express");
const router = express.Router();
const controller = require("./property.controller");
const { verifyAccess, optionalAccess, authorizeModuleAction } = require("../../_shared/token");

router.get("/featured", controller.listFeatured);
// Publicas para el sitio web; con token del CRM devuelven ademas los datos internos.
router.get("/detail/:id", optionalAccess, controller.getDetail);
router.get("/overdue/list", verifyAccess, authorizeModuleAction("property", "view"), controller.listOverdue);
router.post("/visit", controller.visitIncrement);
router.post("/search", optionalAccess, controller.search);
router.post("/upsert", verifyAccess, authorizeModuleAction("property", "create"), controller.upsert);

// Imágenes
router.post("/image/upload", verifyAccess, authorizeModuleAction("property", "update"), controller.uploadImages);
router.post("/image/sort", verifyAccess, authorizeModuleAction("property", "update"), controller.sortImages);
router.delete("/image/:id", verifyAccess, authorizeModuleAction("property", "delete"), controller.deleteImage);
router.post("/status/update", verifyAccess, authorizeModuleAction("property", "update"), controller.updateStatus);
router.delete("/:id", verifyAccess, authorizeModuleAction("property", "delete"), controller.deleteProperty);

module.exports = router;
