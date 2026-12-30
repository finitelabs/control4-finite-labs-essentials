# <span style="color:#059669">Changelog</span>

<!--
Template for a new release entry (copy below the heading, fill in, uncomment):

## v[Version] - YYYY-MM-DD

### Added
- Added

### Fixed
- Fixed

### Changed
- Changed

### Removed
- Removed
-->

## v20261230 - 2026-12-30

### Fixed

- Fixed Network Requests holding on to a network binding after each UDP or
  Wake-on-LAN send. The binding is now released two seconds after the send.
- Fixed the Settings tab clearing a typed setting when the driver turned it
  down. The typed value now stays, with the reason under it, so it can be
  corrected.
- Fixed the Settings tab showing old values after a setting changed elsewhere
  while one of its fields was selected.
- Fixed the Light Relay listing its relay connections in a random order when
  several lights were picked at once. They are now listed by light name.
- Fixed Variable Expressions keeping an old result after a driver it reads from
  updated, until it was restarted. It now follows the new values.
- Fixed a new Sensor Aggregator sometimes listing its humidity connections
  before its temperature connections.

<!-- #ifdef OSS -->

- Fixed the Prerelease Update Channel installing an older release when a newer
  beta was out.
- Fixed Update Drivers going back to an older release after Update Channel was
  set to Production.
- Fixed a failed driver update leaving the driver file empty or cut short. The
  old driver file now stays in place.

<!-- #endif -->

## v20261204 - 2026-12-04

### Fixed

- Fixed Source Volume playing a new source at the old level for two seconds or
  more. A source that takes over from a picked source, such as AirPlay starting
  in a room held at a fixed volume, now gets its own level back about a third of
  a second after it starts, and a picked source gets its fixed level as quickly.
- Fixed Source Volume filling the log with "Unknown device" warnings on every
  source change. It no longer looks up a room's Zones, Now Playing and Screens &
  Lifts entries as if they were devices.

## v20261127 - 2026-11-27

### Changed

- Changed Source Volume to pick sources in up to eight volume groups instead of
  eight Source slots. Each group checks any number of sources from any room, so
  a room that joins another room's audio session can hold that session's source,
  and many sources can share one volume. Sources picked in the Source slots move
  into the groups with their levels on the first start after the update.

## v20261118 - 2026-11-18

### Added

- Added Source Volume, a driver that holds a room at a fixed volume while
  sources you pick play and puts the earlier level back when another source
  takes over.

### Changed

- Changed Network Requests' URL and header values to color their variables, as
  the body does.
- Changed the syntax help in Variable Expressions to cover only what each mode
  can use.

### Fixed

- Fixed Composer listing Humidity Alert's and Sensor Multiplexer's conditionals
  out of order.
- Fixed Network Requests coloring escapes in an HTTP body, which sends them as
  typed, and variables in a hex payload, which takes none.
- Fixed round in Variable Expressions rounding a negative half toward zero
  instead of away from it.

## v20261114 - 2026-11-14

### Added

- Added `json(text, path)` to Variable Expressions, which reads one value from a
  variable that holds JSON, such as `json(PARAM{96,1003}, "$.sensors[0].temp")`.
- Added switching a device through Control4 timers to Humidity Alert. With
  Control Method Timer it sets the selected timers to On, which has no
  countdown, while an alert is active and to Off when it ends. A timer that
  gives a device turned on by hand its own countdown keeps doing so, and no
  longer cuts an alert short.

## v20261113 - 2026-11-13

### Added

- Added Humidity Alert, a driver that raises an alert when moisture raises a
  room's humidity and holds it until the room has dried out. It closes a contact
  output while the alert is active, can switch a relay, light switches or a fan
  speed controller with no Control4 programming, and can ignore humidity the
  whole house shares when a reference sensor is bound.
- Added an optional response to Network Requests webhooks, which answers the
  caller with text you write and the current values of the Control4 variables
  you insert into it.

<!-- #ifdef DRIVERCENTRAL -->

## v20261112 - 2026-11-12

### Added

- Added the Device Programmer, Light Relay, Network Requests, Sensor Aggregator,
  Sensor Multiplexer and Variable Expressions drivers to DriverCentral.

<!-- #endif -->

<!-- #ifndef DRIVERCENTRAL -->

## v20261112 - 2026-11-12

### Fixed

- Fixed saving text with accented letters or characters outside Western European
  alphabets in the Network Requests and Variable Expressions tabs.
- Fixed the Network Requests and Variable Expressions tabs dropping a value's
  zeros, showing nothing for 0 or false, and not updating an entry named only
  with digits.
- Fixed a variable's value being able to break a Variable Expressions equation
  or run as code in it.
- Fixed comparing a text variable with text in a Variable Expressions equation,
  which was always false.
- Fixed a variable that keeps changing holding off a Variable Expressions
  recalculation indefinitely.
- Fixed saving a long request or expression in the Network Requests and Variable
  Expressions tabs slowing the controller.
- Fixed Network Requests' Webhook URL property reading Failed to listen on port
  after a port change or driver update, while the webhook server was listening.
- Fixed Sensor Multiplexer's Selection Changed event leaving the device's name
  out of its programming line in Composer Pro.
- Fixed long names and values running past the edge of the Network Requests and
  Variable Expressions tabs.
- Fixed Sensor Aggregator's and Sensor Multiplexer's contact outputs firing
  Opened or Closed programming when no contact changed.
- Fixed Sensor Multiplexer's contact output not opening when the selected
  input's contact opened.
- Fixed a Network Requests TCP request to a host that never answers waiting
  forever instead of failing after its timeout.

### Changed

- Changed the drivers' icons and documentation header to a new Finite Labs
  Essentials mark.
- Changed the variable browser in the Network Requests and Variable Expressions
  tabs to list the project's agents along with its devices.
- Changed the Variable Expressions preview to explain an error in a plain
  sentence.

## v20260816 - 2026-08-16

### Fixed

- Fixed a device that was expanded and then collapsed disappearing from a
  variable-name search in the Variable Expressions and Network Requests variable
  browser.

## v20260805 - 2026-08-05

### Added

- Added annotated screenshots of the Requests and Expressions tabs to the
  Network Requests and Variable Expressions documentation.

### Fixed

- Fixed Device Programmer, Light Relay, Sensor Aggregator, Sensor Multiplexer
  and Variable Expressions not updating themselves. Copies already installed
  need one manual update in Composer to get this fix.
- Fixed Sensor Multiplexer showing a generic placeholder instead of the Finite
  Labs icon in Composer and on Navigators.
- Fixed the delete button being cut off in the Requests and Expressions tabs.
- Fixed a device a driver shows through a proxy of the same name appearing more
  than once in the Variable Expressions and Network Requests variable browser.
  It now appears once with its own variables listed first, and devices with no
  variables are hidden.
- Fixed the variable browser not refreshing each time it opens. New devices and
  variables now appear and the values shown are current.

## v20260712 - 2026-07-12

### Added

- Added the Network Requests driver, which sends named HTTP, TCP, UDP and
  Wake-on-LAN requests from programming, with variables in them, Sent and Failed
  events and each response kept. It also receives webhooks, guarded by an
  optional key, with a Received event and the payload in a variable.

## v20260711 - 2026-07-11

### Added

- Added the Device Programmer driver.
- Added the Light Relay driver.
- Added the Sensor Aggregator driver.
- Added the Sensor Multiplexer driver.
- Added the Variable Expressions driver.

<!-- #endif -->
