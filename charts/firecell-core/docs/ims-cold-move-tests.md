# IMS cold move (`ims.ha.mode: coldMove`): tests

`coldMove` moves the IMS to a surviving server when its server is lost. The addresses stay the
same and the pods start again on the other server. The P-CSCF and S-CSCF keep registrations and
dialogs in memory only, so a move loses every registration and every call in progress, and each
handset must register again.

UERANSIM has no IMS-AKA / IPsec client, so the voice cases need handsets on a real gNB.

## IT-1: IPsec on a moved host address (no handset)

`tests/lab/ims-cold-move-it1.sh`, run as root on a server of the site (or any Linux host). It
builds the server-b address layout in throwaway network namespaces on a dummy NIC:

- the P-CSCF /32 on a macvlan child;
- the IMS DNN UPF's N6 address as a local address of the same namespace;
- the edge N6 router as a sibling macvlan;
- a UE behind that router.

It then checks:

1. the `via <router> dev ims0 onlink` route, and plain reachability;
2. an ESP transport request and reply (null encryption, HMAC-SHA1, UDP 6100), with the P-CSCF's
   inbound SA counting packets;
3. after the address moves to another namespace with new SAs, the time to the first protected
   reply, without and with a gratuitous ARP;
4. that a request protected with SAs the new holder does not have gets no answer.

It removes everything it created. Exit 0 means every check passed. A build host with kernel 6.8
passed all of them. Not covered: the Kamailio `ims_ipsec_pcscf` module and a handset's IMS-AKA,
which the phone cases below cover.

## Phone cases

Setup:

- the three-server site with the overlay `examples/values-fcha-ims-coldmove.yaml`;
- two VoNR handsets on the site's gNB, registered to IMS;
- a ping on the internet DNN of one handset, running through every case.

Before the first install, remove the four IMS /32s that were put on the central server by hand.

| # | Case | Steps | Pass | Record |
|---|---|---|---|---|
| PH-0 | Baseline | Install. Check the `ims-addr` logs (`added on eno8303 of <node>`), `ims-host-net` Ready on both servers, and the route to the UE IMS pool on each (`ip route show 14.1.1.0/25`). Register both handsets; call A to B, then B to A. | Both calls connect with two-way audio. Each IMS address is on one server only (`arping -D` from the witness server sees one MAC). | ims-addr and ims-host-net logs; call results |
| PH-1 | IT-1 on the edge server | Run `tests/lab/ims-cold-move-it1.sh` on the edge server. | Exit 0. | its output |
| PH-2 | Planned move | Cordon the central server and delete the IMS pods. | The IMS pods start on the edge server with the same addresses. Each handset registers again and a call works both ways. | time from pod delete to `added on ims0`; ARP entry for .167 at the lab router and the gNB host; time until each handset registers (P-CSCF log) and how it noticed: own re-registration, failed call or no recovery; first successful call |
| PH-3 | Central server lost (idle handsets) | Stop the central server the way the HA test plan does for server loss. | The IMS runs on the edge server after the node-loss detection time plus `tolerationSeconds` (30 s) plus the pod start. Handsets register again, and calls work in both directions. Data on the internet DNN is unaffected (judged with the HA test plan's own server-loss pass criteria). The IWF and the PCF do not crash-loop. | each step's time; the voice outage per handset, originating and terminating; ping loss |
| PH-4 | Call in progress during PH-3 | Repeat PH-3 with a call up. | The call drops. A new call works after the handsets register again. | time to the first new call |
| PH-5 | Central server returns | Start the central server again after PH-3. | The IMS stays on the edge server, and no IMS address appears on the central server. | `ip addr` on both servers |
| PH-6 | Terminating restoration | With `ims.pcscf.alternative.enabled` and PCF P-CSCF restoration on, call a handset during the PH-3 gap, before the P-CSCF is back. | The SMF logs a PCF P-CSCF restoration indication and acts on it (address list update or release with reactivation), and the called handset registers again. | whether this path triggers at all: it needs the S-CSCF to still hold the callee's registration, and a cold move of the S-CSCF loses it |
| PH-7 | Edge server lost with the IMS on the central server | Stop the edge server. | Not expected to pass: the IMS DNN's UPF and its N6 router are on the edge server. | the voice outage and what restores it (depends on the UPF takeover and an N6 next hop on the central server) |
| PH-8 | Two P-CSCF addresses in the PCO | Give the SMF two P-CSCF IPv4 addresses (`smf.ims.pcscf_ipv4` as a list, SMF images with the list). | The PDU Session Establishment Accept carries two P-CSCF IPv4 Address containers, in order, and the handset registers to the first. | NAS trace or capture |

The voice outage after a move depends on when each handset registers again. The S-CSCF's
registration lifetime is 604800 s with the current IMS images. A handset that neither calls nor
receives a call may therefore stay unreachable for incoming calls until its next
re-registration, unless the network triggers P-CSCF restoration for it. Record what each handset
does. The result decides which trigger to add: a shorter lifetime, or the SMF-side P-CSCF failure
detection of TS 23.380 V18.2.0 clause 5.8.3, which is optional.
