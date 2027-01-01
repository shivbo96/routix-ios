# Changelog

## 1.0.8

* Fixed: `resolve()` returned nothing when a link matched.
* Events are sent to the journeys API, so `trackLead`, `trackSale` and `trackLinkEvent` work with a publishable key.
* Added `trackSignup`, `trackLogin`, `trackScreen`, `logout`, `resetIdentity`, `getJourneyToken` and `setJourneyToken`.
* Event names are made server safe: "Add To Cart" is sent as `add_to_cart`.
* `trackInstall` no longer sends anything, because `resolve()` already counts the install.

## 1.0.7

* Added Apple's privacy manifest (`PrivacyInfo.xcprivacy`).
* Swift Package Manager installs from the top of the repository.
* CocoaPods: requires iOS 15.0 or later.

## 1.0.5

* Added `anonymous_device_id` persistence and automated mapping to event metadata payloads to resolve conversion attribution gaps.

## 1.0.4

* Unified versioning across all Routix SDKs.
* Standardized README structure with clear Direct vs. Deferred flow distinction.
* Improved attribution reliability with expanded device metadata capture (Screen size, Timezone).
* Added official support for unified event tracking schemas (`trackSale`, `trackCustomEvent`).

## 1.0.0

* Initial release of the Routix iOS SDK.
* Attribution support via Universal Links and deterministic clipboard token recovery.
* High-confidence probabilistic matching fallback.
