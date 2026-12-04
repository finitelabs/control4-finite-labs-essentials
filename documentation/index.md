<!-- Copyright 2026 Finite Labs, LLC. Licensed under the GNU AGPL-3.0. -->

<style>
@media print {
   .noprint {
      visibility: hidden;
      display: none;
   }
   * {
        -webkit-print-color-adjust: exact;
        print-color-adjust: exact;
    }
}
</style>

<img alt="Finite Labs Essentials" src="./images/header.png" width="500"/>

______________________________________________________________________

# <span style="color:#059669">Overview</span>

> DISCLAIMER: This software is neither affiliated with nor endorsed by Control4.

Finite Labs Essentials is a collection of independent Control4 drivers that
extend your system with advanced management capabilities. Each driver operates
standalone and can be installed individually or together.

# <span style="color:#059669">Index</span>

<div style="font-size: small">

- [System Requirements](#system-requirements)
- [Included Drivers](#included-drivers)
  - [Sensor Aggregator](#sensor-aggregator)
  - [Sensor Multiplexer](#sensor-multiplexer)
  - [Device Programmer](#device-programmer)
  - [Light Relay](#light-relay)
  - [Variable Expressions](#variable-expressions)
  - [Network Requests](#network-requests)
  - [Humidity Alert](#humidity-alert)
  - [Source Volume](#source-volume)
- [Installation](#installation)
  <!-- #ifdef DRIVERCENTRAL -->
  - [DriverCentral Cloud Setup](#drivercentral-cloud-setup)
  <!-- #endif -->
  - [Installing the Drivers](#installing-the-drivers)
  <!-- #ifdef DRIVERCENTRAL -->
- [Developer Information](#developer-information)

<!-- #endif -->

- [Support](#support)
- [Changelog](#changelog)

</div>

# <span style="color:#059669">System Requirements</span>

- Control4 OS 3.3+

# <span style="color:#059669">Included Drivers</span>

## Sensor Aggregator

Combine multiple sensor inputs into single aggregated outputs using configurable
functions. Connect up to 20 temperature, 20 humidity, and 20 contact sensor
inputs from other Control4 drivers and produce aggregated output bindings.

**Key features:**

- Numeric aggregation: Mean, Median, Mode, Min, Max, IQR Mean
- Boolean aggregation: Any, All, Majority
- Separate aggregation settings per sensor type
- Dynamic input and output bindings
- Calibration report for identifying sensor offsets

## Sensor Multiplexer

Switch between named groups of sensor inputs, passing the selected group's
values to output bindings. Unlike the Sensor Aggregator which combines N inputs
into 1 via math, the Sensor Multiplexer selects 1-of-N named groups to pass
through.

**Key features:**

- Named input groups (e.g., Away, Home, Sleep)
- Temperature, humidity, and contact sensor support
- Programming command to select the active input
- Event fires when the active selection changes
- Per-name conditionals for programming logic

### Use Case: Thermostat Temperature Source

Use the Sensor Multiplexer with multiple Sensor Aggregators to feed different
temperature readings to a thermostat based on mode:

`Individual Sensors -> Sensor Aggregators (per-mode) -> Sensor Multiplexer -> Thermostat`

1. Create Sensor Aggregator instances for each mode (e.g., Away, Home, Sleep)
1. Connect appropriate sensors to each aggregator
1. Add a Sensor Multiplexer with Input Names set to `Away,Home,Sleep`
1. Connect aggregator outputs to multiplexer inputs
1. Connect multiplexer output to the thermostat
1. Use programming to switch modes via the "Select Input" command

See the individual Sensor Multiplexer documentation for the full walkthrough.

## Device Programmer

Create virtual sensors and relays controllable via Control4 programming. Enter
comma-delimited names per type (temperature, humidity, contact, relay) and the
driver exposes those as output bindings. Programming commands allow setting each
sensor's value or state, and opening, closing, or toggling relays.

**Key features:**

- Create virtual temperature, humidity, and contact sensors
- Create virtual relays that accept Open, Close, and Toggle commands
- Set sensor values and relay states via programming commands
- Dynamic output bindings based on configured names
- Persistent values survive driver restarts

## Light Relay

Gives each light you pick a relay connection, so a driver that switches a relay
can switch the light instead. Closing the relay turns the light on and opening
it turns the light off, and the light's state reports back as the relay's. One
driver instance covers all of a project's lights.

**Key features:**

- Single driver instance supports all your project's lights
- Dynamic relay bindings created per selected light
- Bidirectional state synchronization between light and relay
- Bulk hide all converted lights from navigators

## Variable Expressions

Extend Control4 programming with string building and math on variables. Define
named expressions in a dedicated Composer tab with a variable browser, syntax
highlighting, and a live preview. Each expression publishes its own result
variable and event, and can recalculate automatically when the variables it
references change.

**Key features:**

- Expressions tab with a searchable variable browser and live result preview
- Named expressions with per-expression `<Name> Result` variables and
  `<Name> Calculated` events
- Automatic recompute when referenced variables change, debounced for chatty
  sources
- Equation mode evaluates math; String mode builds text from variables
- Full Lua math library plus common helpers (`abs`, `min`, `max`, `round`, ...)
  and conditionals
- Rendered expression shows each reference as `[Room > Device > Variable]`
- Expressions and last results persist across driver restarts

## Network Requests

Send HTTP, raw TCP, UDP, and Wake-on-LAN commands to devices and services that
have no Control4 driver. Define requests once, by name, in a dedicated Composer
tab, then fire them from programming with a single Send Request command.

**Key features:**

- Requests tab with a searchable variable browser and per-request send history
- HTTP and HTTPS with any method, custom headers, bodies, and basic auth
- Raw TCP and UDP payloads as text (with escapes) or hex bytes; TCP can wait for
  the device's response
- Wake-on-LAN magic packets by MAC address
- Insert live Control4 variable values anywhere with `PARAM{}` tokens
- Per-request `<Name> Sent` / `<Name> Failed` events and a `<Name> Response`
  variable holding the last response
- Inbound webhooks fire `<Name> Received` events with the payload published to a
  `<Name> Payload` variable, guarded by an optional key
- A webhook can answer its caller with a response built from live Control4
  variable values, so other systems can read values by calling it
- Requests, webhooks, and last results persist across driver restarts

## Humidity Alert

Raise an alert when something adds moisture to a room and its humidity rises,
and hold it until the room has dried out. The driver reads a humidity and an
optional temperature connection and closes a contact output while the alert is
active. It looks for a jump above the level the room was resting at, so it needs
no adjustment between a dry winter and a humid summer.

**Key features:**

- Detection modes: Rise, Threshold, Rise or Threshold
- Follows the moisture in the air when the sensor's temperature is connected
- Optional reference sensor elsewhere in the house, so humidity the whole house
  shares does not count as the room's
- Ends an alert when the room has recovered, with a run-on time and a maximum
- Works with fast sensors and with battery sensors that report only large
  changes
- Contact output that fires programming once at the start and once at the end
- Switches a device itself, a bathroom exhaust fan for example, by a relay,
  light switches or a fan speed controller, and turns off only what it turned on
- Events, conditionals, variables and commands for programming

## Source Volume

Hold a room at a fixed volume while one of the sources you picked is playing,
and put the room back to the level it had before when another source takes over.
It suits a source that controls its own volume, such as a computer. Sources you
don't pick are left alone.

**Key features:**

- Any number of sources from any room, in up to eight groups that each have
  their own volume
- Restores the level from before, also after going from one picked source to
  another or turning the room off
- Steps aside when something else sets the volume as the source changes, such as
  Control4's default volumes
- A saved level for each volume device in a room with separate audio and video
  amplifiers
- Events, a conditional, variables and commands for programming

# <span style="color:#059669">Installation</span>

<!-- #ifdef DRIVERCENTRAL -->

## DriverCentral Cloud Setup

> If you already have the
> [DriverCentral Cloud driver](https://drivercentral.io/platforms/control4-drivers/utility/drivercentral-cloud-driver/)
> installed in your project you can continue to
> [Installing the Drivers](#installing-the-drivers).

This driver suite relies on the DriverCentral Cloud driver to manage licensing
and automatic updates. If you are new to using DriverCentral you can refer to
their [Cloud Driver](https://help.drivercentral.io/407519-Cloud-Driver)
documentation for setting it up.

<!-- #endif -->

## Installing the Drivers

<!-- #ifdef DRIVERCENTRAL -->

1. Download the latest `control4-finite-labs-essentials.zip` from
   [DriverCentral](https://drivercentral.io/platforms/control4-drivers/utility/finite-labs-essentials).
1. Extract and install the desired `.c4z` driver files.
1. Use the "Search" tab in Composer Pro to find the driver by name and add it to
   your project.

<!-- #else -->

1. Download the latest `control4-finite-labs-essentials.zip` from
   [Github](https://github.com/finitelabs/control4-finite-labs-essentials/releases/latest).
1. Extract and install the desired `.c4z` driver files.
1. Use the "Search" tab in Composer Pro to find the driver by name and add it to
   your project.

<!-- #endif -->

Each driver includes its own documentation accessible from within Composer Pro.
Refer to the individual driver documentation for detailed property descriptions,
programming reference, and configuration guides.

<!-- #ifdef DRIVERCENTRAL -->

# <span style="color:#059669">Developer Information</span>

<p align="center">
<img alt="Finite Labs" src="./images/finite-labs-logo.png" width="400"/>
</p>

Copyright © 2026 Finite Labs LLC

All information contained herein is, and remains the property of Finite Labs LLC
and its suppliers, if any. The intellectual and technical concepts contained
herein are proprietary to Finite Labs LLC and its suppliers and may be covered
by U.S. and Foreign Patents, patents in process, and are protected by trade
secret or copyright law. Dissemination of this information or reproduction of
this material is strictly forbidden unless prior written permission is obtained
from Finite Labs LLC. For the latest information, please visit
https://drivercentral.io/platforms/control4-drivers/utility/finite-labs-essentials

<!-- #endif -->

# <span style="color:#059669">Support</span>

<!-- #ifdef DRIVERCENTRAL -->

If you have any questions or issues integrating these drivers with Control4, you
can contact us at [%%SUPPORT_EMAIL%%](mailto:__SUPPORT_EMAIL__) or call/text us
at [%%SUPPORT_PHONE%%](tel:__SUPPORT_PHONE__).

<!-- #else -->

If you have any questions or issues integrating these drivers with Control4, you
can file an issue on GitHub:

https://github.com/finitelabs/control4-finite-labs-essentials/issues/new

<a href="https://www.buymeacoffee.com/derek.miller" target="_blank"><img src="https://cdn.buymeacoffee.com/buttons/v2/default-yellow.png" alt="Buy Me A Coffee" style="height: 60px !important;width: 217px !important;" ></a>

<!-- #endif -->

<!-- #embed-changelog -->
