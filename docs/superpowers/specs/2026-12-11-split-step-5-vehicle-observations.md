# Native vehicle observations for split step 5

The managed BeamNG run passed all 14 checks on `d36205aa5b6e3486c02509755fa1889924e39cdd`. This local reference commit has only the suite and its client manifest added to the released `v2.21.0` tree at `1fb9879`. The two files match the guarded observer on the feature branch.

## Fixture and reproduction

Provision a fresh disposable server from trusted `develop` using the pinned Arcade Base playtest provisioner. Verify that it reports `managed=yes`. Select West Coast USA in the generated server configuration and set `MaxCars = 8` and `MaxPlayers = 8`. Start with empty evolving build data. Use the single synced own guest in the manifest, with no personal vehicle left in the managed session. The suite creates its own stock Covet DXi_M, pins the normal random picker to that configuration and sets one traffic car per player and a zero-second head start. It uses a separate synthetic evolving build to measure apply and rebuild. The run restores the configuration, removes its fixture build and car, and removes the observation wrappers.

From the disposable trusted checkout run `make playtest SUITE=cnr_75_vehicle_observation SHA=<full reviewed reference SHA>` with `ARCADE_BASE` pointing to the clean pin. The report records whether each action happened, the observed callback order and the matching local and server keys.

## Observed order

| Path | Observed on the target vehicle |
| --- | --- |
| Practice placement | Before replacement, spawn and replacement fired with the same local ID and server key. BeamMP prepared an edit packet. The placement teleport then produced two reset callbacks and two reset packets. |
| Frozen reset key | The native input reached CNR's reset control. The control performed no teleport and no reset callback or packet appeared. |
| Allowed repair | The same input reached CNR and started one manager teleport. One reset callback and packet followed about one frame later. |
| Deliberate native reset | The first reset callback prepared a reset packet and synchronously invoked the manager's correction. The corrective teleport produced a second reset callback and packet on the next frame. Both observations used the same local ID and server key. |
| Practice AI reset | The owned AI cop's engine reset produced one reset callback and packet. The observed CNR AI report matched that car's current slot and instance. |
| Practice teardown | One destruction callback and packet for the observed AI cop. The runner's vehicle stayed registered. |
| Lobby tuning | Respawn and reset callbacks used the same local ID and server key. The edit packet appeared 15 seconds after the respawn. |
| Lobby replacement | Before replacement, spawn and replacement callbacks fired. The Covet became an ETK 800 with both IDs unchanged, and an edit and a reset packet were prepared. |
| Evolving rebuild | The runner kept both IDs while the tracked placement changed from 2 to 4. The rebuild emitted a replacement and edit, then two reset callbacks and packets. Old AI cars were destroyed and new local AI cars acquired their reused server keys. |
| Final lobby deletion | One destruction callback and packet. The local object and ownership entry both disappeared. |

The probe observes callback dispatch, BeamMP packet preparation and the client's outgoing CNR AI report. It does not inspect server packet arrival or infer server admission from packet preparation. The rebuilt car and server transition back to ready were observed separately from those packet records.

## Consequences for vehicle reports

Use the origin of a reset and the current registered instance. Counting callbacks would count normal placement twice and a single deliberate reset twice after correction. Use the completion of a requested and permitted repair as its observation, and correlate the first external reset observation with the manager's internally generated correction. Setup, rebuild and correction remain distinct sources. Test that the second callback from a correction cannot create a new logical report.

Preserve a locally initiated edit's originating vehicle instance while BeamMP delays its edit packet. Revalidate it against the manager's current registration before accepting the report. Allocate a new instance for a completed replacement even when engine and network IDs stay the same.
