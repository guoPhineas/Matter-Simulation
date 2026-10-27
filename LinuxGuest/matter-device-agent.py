#!/usr/bin/env python3
"""Minimal Linux guest agent for the Matter Simulation development image."""

import argparse
import json
import os
import socket
import struct
import threading
import uuid


def load_configuration(path):
    with open(path, "r", encoding="utf-8") as file:
        configuration = json.load(file)
    return {
        "deviceID": configuration["deviceID"],
        "name": configuration.get("name", "Matter Device"),
        "deviceType": configuration.get("deviceType", "light"),
        "pairingCode": configuration["pairingCode"],
        "port": configuration.get("port", 5540),
        "mdnsName": configuration.get("mdnsName", "matter-device"),
    }


def load_state(path):
    try:
        with open(path, "r", encoding="utf-8") as file:
            return json.load(file)
    except (FileNotFoundError, json.JSONDecodeError):
        return {"isOn": False, "isCommissioned": False}


def save_state(path, state):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    temporary_path = f"{path}.tmp"
    with open(temporary_path, "w", encoding="utf-8") as file:
        json.dump(state, file)
    os.replace(temporary_path, path)


def response_for(message, configuration, state, state_path):
    if message.get("deviceID") != configuration["deviceID"]:
        return None

    kind = message.get("kind")
    if kind == "commission":
        if message.get("pairingCode") == configuration["pairingCode"]:
            state["isCommissioned"] = True
            save_state(state_path, state)
    elif kind == "setPower" and state["isCommissioned"]:
        state["isOn"] = bool(message.get("requestedPower"))
        save_state(state_path, state)
    elif kind == "getState":
        pass

    if kind in {"commission", "setPower", "getState"}:
        return {
            "kind": "state",
            "deviceID": str(uuid.UUID(configuration["deviceID"])),
            "state": {
                "isOn": state["isOn"],
                "isCommissioned": state["isCommissioned"],
            },
        }
    return None


def dns_name(value):
    result = b""
    for label in value.rstrip(".").split("."):
        encoded = label.encode("utf-8")
        result += bytes([len(encoded)]) + encoded
    return result + b"\x00"


def mdns_packet(configuration, address):
    service = "_matter-sim._udp.local."
    instance = f"{configuration['mdnsName']}._matter-sim._udp.local."
    host = f"{configuration['mdnsName']}.local."
    txt = [
        f"id={configuration['deviceID']}",
        f"type={configuration['deviceType']}",
        f"name={configuration['name']}",
    ]
    ptr_data = dns_name(instance)
    pointer = dns_name(service) + struct.pack("!HHI H", 12, 0x8000, 120, len(ptr_data)) + ptr_data
    srv_data = struct.pack("!HHH", 0, 0, configuration["port"]) + dns_name(host)
    srv = dns_name(instance) + struct.pack("!HHI H", 33, 0x8000, 120, len(srv_data)) + srv_data
    txt_data = b"".join(bytes([len(item)]) + item.encode("utf-8") for item in txt)
    txt_record = dns_name(instance) + struct.pack("!HHI H", 16, 0x8000, 120, len(txt_data)) + txt_data
    address_data = socket.inet_aton(address)
    address_record = dns_name(host) + struct.pack("!HHI H", 1, 0x8000, 120, len(address_data)) + address_data
    header = struct.pack("!HHHHHH", 0, 0x8400, 0, 1, 0, 3)
    return header + pointer + srv + txt_record + address_record


def mdns_advertiser(configuration):
    try:
        probe = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        probe.connect(("224.0.0.251", 5353))
        address = probe.getsockname()[0]
        probe.close()
        multicast = socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_UDP)
        multicast.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_TTL, 255)
        multicast.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_LOOP, 1)
        destination = ("224.0.0.251", 5353)
        packet = mdns_packet(configuration, address)
        while True:
            multicast.sendto(packet, destination)
            threading.Event().wait(30)
    except OSError:
        pass


def main():
    parser = argparse.ArgumentParser(description="Matter Simulation Linux guest agent")
    parser.add_argument("--config", default="/etc/matter-device/config.json")
    parser.add_argument("--state", default="/var/lib/matter-device/state.json")
    arguments = parser.parse_args()

    configuration = load_configuration(arguments.config)
    state = load_state(arguments.state)
    threading.Thread(target=mdns_advertiser, args=(configuration,), daemon=True).start()

    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as server:
        server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        server.bind(("0.0.0.0", configuration["port"]))
        print(
            f"{configuration['name']} ({configuration['deviceType']}) "
            f"listening on UDP {configuration['port']}",
            flush=True,
        )

        while True:
            data, address = server.recvfrom(65535)
            try:
                message = json.loads(data.decode("utf-8"))
                response = response_for(message, configuration, state, arguments.state)
                if response is not None:
                    server.sendto(
                        json.dumps(response, separators=(",", ":")).encode("utf-8"),
                        address,
                    )
            except (UnicodeDecodeError, json.JSONDecodeError, KeyError, ValueError):
                continue


if __name__ == "__main__":
    main()
