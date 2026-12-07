/**
 * Shared top-level state bindings for modular Admin CAD classic script components.
 */
var container = null;
var selectedIncidentId = null;
var activeStatusFilter = "all";
var activeLevelFilter = "all";
var searchQuery = "";
var expandedTicketIds = new Set();
var editingLevelTicketIds = new Set();
var editingStatusTicketIds = new Set();
var editingDbscanTicketIds = new Set();
var editingPurgeTicketIds = new Set();
var reporterProfileTicketIds = new Set();
var reporterProfileCache = new Map();
var reporterProfileDeleteState = new Map();
var ticketParticipantsCache = new Map();
var selectedTicketVolunteerMap = new Map();
var ticketVolunteerDeleteState = new Map();
var expandedReportedAccountIds = new Set();
var findUserDirectory = [];
var findUserSearchQuery = "";
var selectedFindUserId = null;
var findUserDeleteState = new Map();
var adminBroadcastDraft = "";
var adminBroadcastSending = false;
var adminBroadcastPreview = null;
var adminDirectMessageTarget = null;
var adminDirectMessageDraft = "";
var adminDirectMessageSending = false;
var unmaskedContactTicketIds = new Set();
var adminMap = null;
var markersLayer = null;
var clusterLayer = null;
var cartesianLayer = null;
var routeLayer = null;
var activeCartesianIncidentId = null;
var showTriageModal = false;
var showPrintModal = false;
var spatialFilterLayer = null;
var cadLocationFilter = {
  provinceId: "", provinceName: "",
  regencyId: "", regencyName: "",
  districtId: "", districtName: "",
  villageId: "", villageName: "",
  radiusM: "", outerDistanceM: "",
  autoLocateEnabled: false, autoLocateSource: "", autoLocateAccuracyM: null, isAutoLocating: false,
  boundaryRings: null, boundaryBbox: null, centerLat: null, centerLng: null, zoom: null,
  effectiveRadiusM: null, resolvedLevel: "", resolvedLabel: "",
  provinces: [], regencies: [], districts: [], villages: [],
  initialized: false, requestSeq: 0, collapsed: false,
};
var render = function () {};
