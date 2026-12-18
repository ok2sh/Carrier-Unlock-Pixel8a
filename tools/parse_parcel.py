#!/usr/bin/env python3

import re
import sys
from pathlib import Path


class ParcelReader:
    def __init__(self, words):
        self.words = words
        self.position = 0

    def read_int(self):
        if self.position >= len(self.words):
            raise ValueError("parcel ended unexpectedly")
        value = self.words[self.position]
        self.position += 1
        return value - (1 << 32) if value >= (1 << 31) else value

    def read_count(self):
        count = self.read_int()
        if count < 0:
            raise ValueError(f"negative list count: {count}")
        return count

    def read_string16(self):
        length = self.read_int()
        if length < 0:
            return "<null>"
        word_count = ((length + 1) * 2 + 3) // 4
        data = self.read_bytes(word_count * 4)
        return data[: length * 2].decode("utf-16-le", errors="replace")

    def read_string8(self):
        length = self.read_int()
        if length < 0:
            return "<null>"
        word_count = (length + 1 + 3) // 4
        data = self.read_bytes(word_count * 4)
        return data[:length].decode("utf-8", errors="replace")

    def read_bytes(self, length):
        if self.position * 4 + length > len(self.words) * 4:
            raise ValueError("parcel ended while reading a string")
        data = b"".join(
            word.to_bytes(4, "little")
            for word in self.words[self.position : self.position + (length + 3) // 4]
        )
        self.position += (length + 3) // 4
        return data


def parse_words(path):
    words = []
    with Path(path).open(encoding="utf-8", errors="replace") as source:
        for line in source:
            if not line.startswith("0x"):
                continue
            body = re.sub(r"^0x[0-9a-fA-F]+:\s*", "", line.rstrip())
            body = re.sub(r"\s*'.*$", "", body)
            words.extend(int(token, 16) for token in body.split() if re.fullmatch(r"[0-9a-fA-F]{8}", token))
    return words


def policy_name(value):
    return {
        0: "CARRIER_RESTRICTION_DEFAULT_NOT_ALLOWED",
        1: "CARRIER_RESTRICTION_DEFAULT_ALLOWED",
    }.get(value, "UNKNOWN")


def multisim_name(value):
    names = [
        "MULTISIM_POLICY_NONE",
        "MULTISIM_POLICY_ONE_VALID_SIM_MUST_BE_PRESENT",
        "MULTISIM_POLICY_APPLY_TO_ALL_SLOTS",
        "MULTISIM_POLICY_APPLY_TO_ONLY_SLOT_1",
        "MULTISIM_POLICY_VALID_SIM_MUST_PRESENT_ON_SLOT_1",
        "MULTISIM_POLICY_ACTIVE_SERVICE_ON_SLOT_1_TO_UNBLOCK_OTHER_SLOTS",
        "MULTISIM_POLICY_ACTIVE_SERVICE_ON_ANY_SLOT_TO_UNBLOCK_OTHER_SLOTS",
        "MULTISIM_POLICY_ALL_SIMS_MUST_BE_VALID",
        "MULTISIM_POLICY_SLOT_POLICY_OTHER",
    ]
    return names[value] if 0 <= value < len(names) else "UNKNOWN"


def status_name(value):
    return {0: "UNKNOWN", 1: "NOT_RESTRICTED", 2: "RESTRICTED"}.get(value, "UNKNOWN")


def read_identifier_list(reader, label):
    count = reader.read_count()
    print(f"{label} carriers: {count}")
    for index in range(1, count + 1):
        if reader.read_int() == 0:
            print(f"  #{index} <null>")
            continue
        mcc, mnc, spn, imsi, gid1, gid2 = [reader.read_string16() for _ in range(6)]
        carrier_id = reader.read_int()
        specific_carrier_id = reader.read_int()
        print(
            f"  #{index} MCC={mcc} MNC={mnc} SPN={spn} IMSI={imsi} GID1={gid1} "
            f"GID2={gid2} carrierId={carrier_id} specificCarrierId={specific_carrier_id}"
        )


def read_info_list(reader, label):
    count = reader.read_count()
    print(f"{label} CarrierInfo list: {count}")
    for index in range(1, count + 1):
        if reader.read_int() == 0:
            print(f"  #{index} <null>")
            continue
        mcc, mnc, spn, gid1, gid2, imsi, iccid, impi = [reader.read_string8() for _ in range(8)]
        ehplmn = [reader.read_string16() for _ in range(reader.read_count())]
        print(
            f"  #{index} MCC={mcc} MNC={mnc} SPN={spn} GID1={gid1} GID2={gid2} "
            f"IMSI={imsi} ICCID={iccid} IMPI={impi} EHPLMN={','.join(ehplmn) if ehplmn else '<none>'}"
        )


def main(path):
    words = parse_words(path)
    if len(words) < 3:
        raise ValueError("no parcel data found")
    reader = ParcelReader(words)
    exception = reader.read_int()
    nonnull = reader.read_int()

    print("==========================================================")
    print("CARRIER RESTRICTION RULES")
    print("==========================================================")
    if exception != 0 or nonnull == 0:
        raise ValueError(f"call failed or returned null (exception={exception}, nonnull={nonnull})")

    read_identifier_list(reader, "Allowed")
    read_identifier_list(reader, "Excluded")
    default = reader.read_int()
    multisim = reader.read_int()
    status = reader.read_int()
    print(f"Policy Config Default Type: {default} ({policy_name(default)})")
    print(f"Multi-SIM Behavior Policy : {multisim} ({multisim_name(multisim)})")
    print(f"Restriction Status        : {status} ({status_name(status)})")
    read_info_list(reader, "Allowed")
    read_info_list(reader, "Excluded")
    print(f"Use Carrier Lock Info     : {'true' if reader.read_int() else 'false'}")

    if reader.position < len(words):
        print(
            f"Trailing words (unparsed)  : {len(words) - reader.position}, "
            f"first=0x{words[reader.position]:08x}"
        )
    print("==========================================================")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        print(f"Usage: {sys.argv[0]} <parcel_dump_file>", file=sys.stderr)
        sys.exit(2)
    try:
        main(sys.argv[1])
    except (OSError, ValueError) as error:
        print(f"ERROR: {error}", file=sys.stderr)
        sys.exit(1)
