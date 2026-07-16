# Native Meal Camera and Nutrition Review Design

**Status:** Approved visual direction, implementation design ready for review
**Date:** 2026-07-17
**Product:** Good Day Guild for iPhone
**Platform:** iOS 17 or newer, SwiftUI with supported UIKit camera integration

## Goal

Implement the selected **Native Focus** meal camera and the selected **summary-first nutrition review**. A person can take or choose a meal photo, explicitly request analysis, review estimated calories and macros, edit the prefilled result, and explicitly log the meal.

The redesign must preserve the current local-first, privacy, draft-recovery, strict-schema, and HealthKit reconciliation behavior.

## Selected Experience

### Camera: Native Focus

The camera is a full-screen, portrait capture surface with restrained controls and no decorative scan animation.

The visible hierarchy is:

1. close;
2. flash mode;
3. one short instruction: `Keep the whole plate visible`;
4. photo-library access;
5. one large shutter;
6. camera switch.

The live meal image remains visually dominant. Controls use native-looking dark scrims, SF Symbols, and 44-point minimum touch targets. The shutter uses a 76-point visual circle with a larger semantic tap target.

The camera does not analyze or save a meal automatically. Successful capture returns immediately to the existing sanitized-photo preparation flow.

### Prepared Photo

After capture or library selection, the app:

- displays the sanitized preview;
- states that metadata was removed;
- offers the existing optional note;
- requires current consent;
- requires an explicit `Analyze Meal` action; and
- keeps Manual Entry available.

The source-selection controls collapse after a photo is prepared so the photo, note, and next action receive priority. Replacing a prepared photo remains an explicit action.

### Nutrition Review

The completed analysis opens a summary-first review:

1. sanitized meal thumbnail;
2. editable meal name and local meal time;
3. `Editable estimate` and qualitative confidence;
4. best calories;
5. lower-to-upper calorie range;
6. protein, carbohydrates, fat, and fibre;
7. detected items;
8. optional clarification;
9. assumptions and uncertainty;
10. explicit `Log meal · N kcal` action.

Best calories and the range are separate, prominent elements. Every value is described as estimated. No value is described as measured.

The fixed bottom action saves locally first. Supporting copy must not promise successful Apple Health writing because HealthKit reconciliation can remain pending or fail retryably.

## Camera Architecture

### Supported Picker Pipeline

Keep `UIImagePickerController` as the camera and media-delivery owner. Use its documented `cameraOverlayView` extension point and set `showsCameraControls = false` to install the selected Native Focus controls.

The custom overlay may use only public picker behavior:

- close invokes the existing cancel callback;
- shutter invokes `takePicture()`;
- flash cycles through supported off, auto, and on modes;
- camera switch changes `cameraDevice` only when the requested camera exists;
- photo-library access dismisses the camera and opens the existing `PhotosPicker`; and
- a second shutter tap is ignored after capture begins.

The implementation must not inspect, subclass, or modify the picker's private view hierarchy.

### Camera Limitations

The first implementation intentionally excludes:

- pinch zoom;
- tap-to-focus controls;
- manual exposure;
- lens selection;
- multi-shot capture;
- landscape camera UI; and
- an exact crop guarantee from the visual guide.

These require AVFoundation ownership and are not needed for the approved Native Focus experience. The camera remains a full-screen portrait picker.

### Capture Data Flow

Capture keeps the established path:

```text
Native Focus overlay
  -> UIImagePickerController result
  -> MealPhotoInput
  -> MealPhotoPreparation
  -> PhotoPreprocessor
  -> orientation normalization
  -> EXIF/location removal
  -> bounded JPEG
  -> sanitized preview
  -> consent
  -> explicit Analyze Meal
```

No raw image is added to persistence. The confirmed meal continues not to retain its source photograph by default.

### Simulator and Device Behavior

The simulator receives a deterministic fake camera-preview fixture for UI and accessibility testing. It cannot claim hardware-camera acceptance.

Physical-device acceptance covers:

- first camera permission prompt;
- permission denial and recovery copy;
- close without capture;
- library handoff;
- flash availability;
- camera switching;
- one successful capture;
- double-shutter suppression;
- background interruption; and
- VoiceOver control labels.

## Review Data Model

### Preserve Strict AI Estimates

`MealEstimate` remains the strict remote/model estimate:

- its aggregate nutrition must equal the sum of its item rows;
- remote decoding continues to recalculate totals from items;
- the OpenAI/proxy schema does not change; and
- existing strict validator and parity tests remain authoritative.

### Add a Local Reviewed Override

Add a local review representation:

```swift
struct ReviewedMealEstimate: Equatable, Sendable {
    var estimate: MealEstimate
    var nutritionOverride: NutritionValues?

    var effectiveNutrition: NutritionValues {
        nutritionOverride ?? estimate.nutrition
    }
}
```

The user edits meal-level lower, best, and upper calories plus protein, carbohydrates, fat, and fibre through `nutritionOverride`.

The override is local review state, not an AI response and not part of the proxy contract.

### Override Validation

A reviewed override is valid only when:

- lower calories are at least `0`;
- best calories are from `1...10_000`;
- upper calories are at most `12_000`;
- `lower <= best <= upper`;
- every macro is finite; and
- every macro is from `0...1_000` grams.

An override equal to the current item sum is canonicalized to `nil`.

### Item Edits While an Override Exists

Editing, adding, or removing a detected item recalculates the strict base estimate but does not silently delete the user's meal-level override.

When the override differs from the item sum, the review shows:

- `Meal totals edited separately from detected items`; and
- a visible `Use item sum` action.

`Use item sum` clears the override. The app never proportionally redistributes a meal-level edit across detected items and never creates a synthetic item with negative nutrition.

### Persistence Compatibility

Persist the review state inside the existing pending draft's `estimateData` field using a versioned local wrapper:

```swift
struct PersistedMealReview: Codable {
    let version: Int
    let estimate: MealEstimate
    let nutritionOverride: NutritionValues?
}
```

Loading attempts the wrapper first and then falls back to the legacy plain `MealEstimate` payload with `nutritionOverride = nil`.

This avoids a SwiftData schema migration and keeps existing pending drafts readable.

### Confirmation

Confirmation persists:

- `effectiveNutrition` as the confirmed meal aggregate;
- the reviewed detected-item rows unchanged;
- the selected clarification answer;
- confidence, assumptions, and warnings;
- the original optional note; and
- the existing stable meal identity and HealthKit revision behavior.

The persisted `Meal` already validates aggregate and item nutrition independently, so a transparent user override does not weaken the remote estimate validator.

Fuel and HealthKit reconciliation use `effectiveNutrition` exactly once.

## Review Interface

### Summary

The summary contains stable accessibility identifiers:

- `mealReview.summary`;
- `mealReview.summary.calories`;
- `mealReview.summary.range`;
- `mealReview.summary.macro.protein`;
- `mealReview.summary.macro.carbs`;
- `mealReview.summary.macro.fat`; and
- `mealReview.summary.macro.fibre`.

The four macros use a horizontal layout at ordinary Dynamic Type sizes and a vertical or two-column adaptive layout at accessibility sizes. Values use monospaced digits without aggressive text shrinking.

### Edit Nutrition

`Edit values` opens a separate sheet containing:

- meal name;
- local meal date and time;
- lower, best, and upper calories;
- protein;
- carbohydrates;
- fat;
- fibre;
- optional note; and
- access to detected-item editing.

Numeric fields use decimal or numeric keyboards as appropriate. Each field has a persistent visible label. Inline validation appears beside the affected field, announces through accessibility, and blocks saving.

Saving returns to the summary and updates `effectiveNutrition` immediately.

### Detected Items

Detected items remain from `1...30` rows. Each row:

- wraps long names and portions;
- exposes estimated calories and macros;
- provides named Edit and Remove controls;
- retains Add Item;
- recalculates the strict item sum after edits; and
- displays the override mismatch message when applicable.

### Clarification and Uncertainty

Clarification keeps two to four visible options. The selected option exposes the selected accessibility trait. Selecting clarification records context only and does not silently change nutrition.

Assumptions, confidence reasons, and warnings remain editable through the existing provenance editor, but they follow the primary nutrition summary and item content.

## Error and Recovery Behavior

- Camera cancellation creates no draft and changes no Fuel value.
- Camera unavailability offers Choose Photo and Manual Entry.
- Photo preparation failure leaves the source actions available.
- Consent decline makes no request and retains Manual Entry.
- Analysis failure keeps the sanitized draft with Retry and Manual Entry.
- Dismissing an unsubmitted prepared photo requires an explicit Cancel or Discard Photo choice.
- Dismissing a persisted or reviewed draft requires Keep Draft or Discard Draft.
- Backgrounding saves valid reviewed fields and the optional nutrition override.
- Invalid review values keep the current screen visible, identify the affected field, and do not alter Fuel or HealthKit.
- Confirmation failure keeps the reviewed draft and offers an actionable retry path.

## Accessibility and Motion

- Every control is at least 44 by 44 points.
- Camera framing graphics are decorative and hidden from VoiceOver.
- Camera controls use explicit labels: `Close camera`, `Flash mode`, `Choose photo`, `Take meal photo`, and `Switch camera`.
- VoiceOver order on review is summary, items, clarification/context, then confirmation.
- Calories and range are separate VoiceOver elements and both say `estimated`.
- Each macro combines its label, value, and unit.
- Async transitions announce Photo ready, Analyzing, analysis failure, and completed summary.
- Validation moves focus to the first invalid field.
- Dynamic Type supports Accessibility XXXL without clipped values or hidden actions.
- Reduce Motion disables decorative transitions; the UI uses only short opacity or native sheet transitions.
- A successful shutter and successful meal confirmation may use one restrained haptic each.

## File Boundaries

### Create

- `ios-health-sync/MealCameraOverlayView.swift`
  - Native Focus camera overlay, public picker controls, accessibility, and double-capture state.
- `ios-health-sync/MealNutritionReviewEditor.swift`
  - Prefilled meal-level nutrition editor and validation presentation.

### Modify

- `ios-health-sync/MealCaptureView.swift`
  - camera overlay integration, library handoff, prepared-photo hierarchy, and callbacks.
- `ios-health-sync/MealReviewView.swift`
  - summary-first layout, thumbnail, adaptive macros, override state, mismatch disclosure, and fixed confirmation action.
- `ios-health-sync/MealAnalysisDomain.swift`
  - reviewed estimate type, effective nutrition, and override validation without weakening strict estimate validation.
- `ios-health-sync/MealPersistence.swift`
  - versioned review wrapper with legacy fallback.
- `ios-health-sync/NutritionDomain.swift`
  - conversion from reviewed estimate to confirmed meal using effective nutrition.
- `ios-health-sync/RootTabView.swift`
  - updated reviewed estimate callback types only.
- `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`
  - source membership for the two new files.
- `ios-health-sync/HabitHealthSyncTests/MealAnalysisTests.swift`
  - review override, persistence fallback, confirmation, and camera overlay state tests.
- `ios-health-sync/HabitHealthSyncUITests/MealCaptureSmokeTests.swift`
  - Native Focus fixture, summary-first review, editing, Dynamic Type, accessibility, cancellation, and one-time confirmation.
- `ios-health-sync/README.md`
  - selected camera/review behavior and physical-device acceptance.

## Verification

Automated verification must cover:

- strict AI estimate totals still equal item totals;
- valid and invalid nutrition overrides;
- effective nutrition fallback and override selection;
- overrides equal to item sums canonicalize to nil;
- item edits retain an explicit override;
- Use Item Sum clears the override;
- legacy pending estimate payloads still load;
- new persisted review payloads round-trip;
- confirmation uses effective nutrition while preserving detected items;
- Fuel changes exactly once;
- clarification never changes nutrition;
- camera fixture controls meet accessibility requirements;
- camera cancel creates no draft;
- review summary remains first and visible;
- all seven editable nutrition fields persist;
- invalid fields block Save and Log Meal;
- standard and Accessibility XXXL layouts remain operable; and
- the generic device build succeeds without code signing.

Physical-device verification must remain explicitly separate from simulator and source evidence.

## Acceptance Criteria

The feature is complete when:

1. the center Meal action can open the selected Native Focus camera;
2. the person can close, choose a photo, capture once, control supported flash, and switch cameras;
3. every captured image still passes through the existing sanitizer before consent or analysis;
4. analysis remains an explicit action;
5. the review opens with calories, range, and four macros visible before item detail;
6. all prefilled meal-level values can be edited and recovered after backgrounding;
7. the review clearly distinguishes a user override from the detected-item sum;
8. Log Meal uses the reviewed effective nutrition exactly once;
9. no camera cancel, invalid edit, or unconfirmed estimate changes Fuel or HealthKit;
10. Dynamic Type, VoiceOver, Reduce Motion, dark mode, and 44-point controls satisfy the stated requirements; and
11. all automated tests, plist checks, diff checks, and required builds pass.
