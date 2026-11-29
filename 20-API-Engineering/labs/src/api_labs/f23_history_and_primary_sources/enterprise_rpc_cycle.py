"""The Enterprise RPC Cycle: CORBA GIOP/CDR, XML-RPC, SOAP/WSDL, and Protobuf/gRPC.

Models the wire formats, serialization protocols, and failure semantics across
four generations of enterprise RPC to prove why distributed objects failed and
what modern RPC frameworks kept versus discarded.

Primary references:
- RFC 5531: RPC: Remote Procedure Call Protocol Specification Version 2
- RFC 4506: XDR: External Data Representation Standard
- OMG CORBA 3.0.3 Part 2: Interoperability (GIOP/IIOP) (formal/04-03-01)
- Sun Microsystems SMLI TR-94-29: A Note on Distributed Computing (Waldo et al.)
- Dave Winer: XML-RPC Specification (1998)
- W3C SOAP Version 1.2 Part 1: Messaging Framework
- gRPC over HTTP/2 Specification (grpc/grpc doc/PROTOCOL-HTTP2.md)
"""

from __future__ import annotations

import enum
import struct
import xml.etree.ElementTree as ET
from dataclasses import dataclass, field
from typing import Any, Final, cast

# -----------------------------------------------------------------------------
# 1. CORBA GIOP 1.2 & CDR (Common Data Representation)
# -----------------------------------------------------------------------------

GIOP_MAGIC: Final[bytes] = b"GIOP"
GIOP_VERSION_1_2: Final[tuple[int, int]] = (1, 2)


class GIOPMessageType(enum.IntEnum):
    """GIOP 1.2 message types (OMG formal/04-03-01 Section 15.4.1)."""

    REQUEST = 0
    REPLY = 1
    CANCEL_REQUEST = 2
    LOCATE_REQUEST = 3
    LOCATE_REPLY = 4
    CLOSE_CONNECTION = 5
    MESSAGE_ERROR = 6
    FRAGMENT = 7


class CDRByteOrder(enum.IntEnum):
    """Endianness flag in GIOP header (bit 0 of flags byte)."""

    BIG_ENDIAN = 0
    LITTLE_ENDIAN = 1


@dataclass(frozen=True)
class GIOPHeader:
    """GIOP 1.2 12-byte fixed header (OMG formal/04-03-01 Section 15.4.1)."""

    magic: bytes
    major: int
    minor: int
    flags: int
    message_type: GIOPMessageType
    message_size: int

    def encode(self) -> bytes:
        endian_char = "<" if (self.flags & 1) else ">"
        return struct.pack(
            f"{endian_char}4sBBBB I",
            self.magic,
            self.major,
            self.minor,
            self.flags,
            self.message_type,
            self.message_size,
        )

    @classmethod
    def decode(cls, data: bytes) -> GIOPHeader:
        if len(data) < 12:
            raise ValueError(f"GIOP header requires 12 bytes, got {len(data)}")
        magic = data[0:4]
        if magic != GIOP_MAGIC:
            raise ValueError(f"Invalid GIOP magic: {magic!r}")
        major = data[4]
        minor = data[5]
        flags = data[6]
        msg_type_val = data[7]
        endian_char = "<" if (flags & 1) else ">"
        (msg_size,) = struct.unpack_from(f"{endian_char}I", data, 8)
        return cls(
            magic=magic,
            major=major,
            minor=minor,
            flags=flags,
            message_type=GIOPMessageType(msg_type_val),
            message_size=msg_size,
        )


class CDRBuffer:
    """Common Data Representation (CDR) serializer with natural byte alignment.

    CDR aligns primitives to their natural size:
    - 2-byte short aligns to 2-byte boundary
    - 4-byte long aligns to 4-byte boundary
    - 8-byte double aligns to 8-byte boundary
    """

    def __init__(self, byte_order: CDRByteOrder = CDRByteOrder.BIG_ENDIAN) -> None:
        self.byte_order = byte_order
        self._endian_fmt = ">" if byte_order == CDRByteOrder.BIG_ENDIAN else "<"
        self._buffer = bytearray()

    @property
    def data(self) -> bytes:
        return bytes(self._buffer)

    def _align(self, boundary: int) -> int:
        remainder = len(self._buffer) % boundary
        pad = (boundary - remainder) % boundary
        if pad > 0:
            self._buffer.extend(b"\x00" * pad)
        return pad

    def write_short(self, value: int) -> None:
        self._align(2)
        self._buffer.extend(struct.pack(f"{self._endian_fmt}h", value))

    def write_long(self, value: int) -> None:
        self._align(4)
        self._buffer.extend(struct.pack(f"{self._endian_fmt}i", value))

    def write_ulong(self, value: int) -> None:
        self._align(4)
        self._buffer.extend(struct.pack(f"{self._endian_fmt}I", value))

    def write_double(self, value: float) -> None:
        self._align(8)
        self._buffer.extend(struct.pack(f"{self._endian_fmt}d", value))

    def write_string(self, value: str) -> None:
        raw = value.encode("utf-8") + b"\x00"
        self.write_ulong(len(raw))
        self._buffer.extend(raw)


class CDRReader:
    """Common Data Representation (CDR) deserializer with natural alignment."""

    def __init__(
        self,
        data: bytes,
        offset: int = 0,
        byte_order: CDRByteOrder = CDRByteOrder.BIG_ENDIAN,
    ) -> None:
        self.data = data
        self.offset = offset
        self._endian_fmt = ">" if byte_order == CDRByteOrder.BIG_ENDIAN else "<"

    def _align(self, boundary: int) -> None:
        remainder = self.offset % boundary
        pad = (boundary - remainder) % boundary
        self.offset += pad

    def read_short(self) -> int:
        self._align(2)
        (val,) = struct.unpack_from(f"{self._endian_fmt}h", self.data, self.offset)
        self.offset += 2
        return int(val)

    def read_long(self) -> int:
        self._align(4)
        (val,) = struct.unpack_from(f"{self._endian_fmt}i", self.data, self.offset)
        self.offset += 4
        return int(val)

    def read_ulong(self) -> int:
        self._align(4)
        (val,) = struct.unpack_from(f"{self._endian_fmt}I", self.data, self.offset)
        self.offset += 4
        return int(val)

    def read_double(self) -> float:
        self._align(8)
        (val,) = struct.unpack_from(f"{self._endian_fmt}d", self.data, self.offset)
        self.offset += 8
        return float(val)

    def read_string(self) -> str:
        length = self.read_ulong()
        raw = self.data[self.offset : self.offset + length]
        self.offset += length
        return raw[:-1].decode("utf-8")


@dataclass(frozen=True)
class CORBAObjectReference:
    """Interoperable Object Reference (IOR) representing distributed object state."""

    type_id: str
    host: str
    port: int
    object_key: bytes

    def is_local(self, current_host: str, current_port: int) -> bool:
        return self.host == current_host and self.port == current_port


# -----------------------------------------------------------------------------
# 2. XML-RPC (1998)
# -----------------------------------------------------------------------------


def encode_xmlrpc_call(method_name: str, params: list[Any]) -> str:
    """Encode an XML-RPC request according to Dave Winer's 1998 specification."""
    root = ET.Element("methodCall")
    method_el = ET.SubElement(root, "methodName")
    method_el.text = method_name
    params_el = ET.SubElement(root, "params")
    for param in params:
        p_el = ET.SubElement(params_el, "param")
        v_el = ET.SubElement(p_el, "value")
        _serialize_xmlrpc_value(v_el, param)
    raw_str = ET.tostring(root, encoding="utf-8").decode("utf-8")
    return str(raw_str)


def decode_xmlrpc_call(xml_text: str) -> tuple[str, list[Any]]:
    """Decode an XML-RPC request payload into method name and arguments."""
    root = ET.fromstring(xml_text)  # noqa: S314
    method_el = root.find("methodName")
    if method_el is None or not method_el.text:
        raise ValueError("Missing or empty methodName element")
    method_name = method_el.text.strip()
    params_el = root.find("params")
    params: list[Any] = []
    if params_el is not None:
        for p in params_el.findall("param"):
            v = p.find("value")
            if v is not None:
                params.append(_deserialize_xmlrpc_value(v))
    return method_name, params


def encode_xmlrpc_fault(fault_code: int, fault_string: str) -> str:
    """Encode an XML-RPC fault response."""
    root = ET.Element("methodResponse")
    fault_el = ET.SubElement(root, "fault")
    v_el = ET.SubElement(fault_el, "value")
    s_el = ET.SubElement(v_el, "struct")

    # Member 1: faultCode
    m1 = ET.SubElement(s_el, "member")
    n1 = ET.SubElement(m1, "name")
    n1.text = "faultCode"
    v1 = ET.SubElement(m1, "value")
    i1 = ET.SubElement(v1, "int")
    i1.text = str(fault_code)

    # Member 2: faultString
    m2 = ET.SubElement(s_el, "member")
    n2 = ET.SubElement(m2, "name")
    n2.text = "faultString"
    v2 = ET.SubElement(m2, "value")
    s2 = ET.SubElement(v2, "string")
    s2.text = fault_string

    raw_str = ET.tostring(root, encoding="utf-8").decode("utf-8")
    return str(raw_str)


def _serialize_xmlrpc_value(parent: ET.Element, value: Any) -> None:
    if isinstance(value, bool):
        el = ET.SubElement(parent, "boolean")
        el.text = "1" if value else "0"
    elif isinstance(value, int):
        el = ET.SubElement(parent, "int")
        el.text = str(value)
    elif isinstance(value, float):
        el = ET.SubElement(parent, "double")
        el.text = str(value)
    elif isinstance(value, str):
        el = ET.SubElement(parent, "string")
        el.text = value
    elif isinstance(value, dict):
        s_el = ET.SubElement(parent, "struct")
        val_dict = cast("dict[object, object]", value)
        for k, v in val_dict.items():
            m_el = ET.SubElement(s_el, "member")
            n_el = ET.SubElement(m_el, "name")
            n_el.text = str(k)
            val_el = ET.SubElement(m_el, "value")
            _serialize_xmlrpc_value(val_el, v)
    elif isinstance(value, (list, tuple)):
        a_el = ET.SubElement(parent, "array")
        d_el = ET.SubElement(a_el, "data")
        val_seq = cast("list[object]", list(value))  # pyright: ignore[reportUnknownArgumentType]
        for item in val_seq:
            val_el = ET.SubElement(d_el, "value")
            _serialize_xmlrpc_value(val_el, item)
    else:
        el = ET.SubElement(parent, "string")
        el.text = str(value)


def _deserialize_xmlrpc_value(val_el: ET.Element) -> Any:
    for child in val_el:
        tag = child.tag
        if tag in ("int", "i4"):
            return int(child.text or "0")
        if tag == "boolean":
            return (child.text or "").strip() == "1"
        if tag == "double":
            return float(child.text or "0.0")
        if tag == "string":
            return child.text or ""
        if tag == "struct":
            out_dict: dict[str, Any] = {}
            for member in child.findall("member"):
                m_name = member.find("name")
                m_val = member.find("value")
                if m_name is not None and m_name.text and m_val is not None:
                    out_dict[m_name.text.strip()] = _deserialize_xmlrpc_value(m_val)
            return out_dict
        if tag == "array":
            out_list: list[Any] = []
            data_el = child.find("data")
            if data_el is not None:
                for v in data_el.findall("value"):
                    out_list.append(_deserialize_xmlrpc_value(v))
            return out_list
    return val_el.text or ""


# -----------------------------------------------------------------------------
# 3. SOAP 1.1 and SOAP 1.2
# -----------------------------------------------------------------------------


def encode_soap11_request(action: str, body_xml: str) -> str:
    """Encode a SOAP 1.1 request envelope."""
    return (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<soapenv:Envelope xmlns:soapenv="http://schemas.xmlsoap.org/soap/envelope/" '
        'xmlns:api="http://example.com/api">\n'
        "  <soapenv:Header/>\n"
        "  <soapenv:Body>\n"
        f"    <api:{action}>\n"
        f"      {body_xml}\n"
        f"    </api:{action}>\n"
        "  </soapenv:Body>\n"
        "</soapenv:Envelope>"
    )


def encode_soap12_fault(code: str, reason: str) -> str:
    """Encode a SOAP 1.2 Fault message according to W3C SOAP 1.2 Part 1."""
    return (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<soap:Envelope xmlns:soap="http://www.w3.org/2003/05/soap-envelope">\n'
        "  <soap:Body>\n"
        "    <soap:Fault>\n"
        "      <soap:Code>\n"
        f"        <soap:Value>soap:{code}</soap:Value>\n"
        "      </soap:Code>\n"
        "      <soap:Reason>\n"
        f'        <soap:Text xml:lang="en">{reason}</soap:Text>\n'
        "      </soap:Reason>\n"
        "    </soap:Fault>\n"
        "  </soap:Body>\n"
        "</soap:Envelope>"
    )


# -----------------------------------------------------------------------------
# 4. Protocol Buffers: Varint, ZigZag, TLV, and Unknown Field Invariants
# -----------------------------------------------------------------------------


class WireType(enum.IntEnum):
    """Protobuf wire types (Protocol Buffers Encoding Specification)."""

    VARINT = 0
    FIXED64 = 1
    LENGTH_DELIMITED = 2
    START_GROUP = 3  # Deprecated
    END_GROUP = 4  # Deprecated
    FIXED32 = 5


def encode_varint(value: int) -> bytes:
    """Encode an unsigned integer as a 7-bit varint."""
    if value < 0:
        raise ValueError("Varint values must be non-negative")
    out = bytearray()
    while True:
        towrite = value & 0x7F
        value >>= 7
        if value:
            out.append(towrite | 0x80)
        else:
            out.append(towrite)
            break
    return bytes(out)


def decode_varint(data: bytes, offset: int = 0) -> tuple[int, int]:
    """Decode a 7-bit varint from data at offset. Returns (value, new_offset)."""
    res = 0
    shift = 0
    idx = offset
    while True:
        if idx >= len(data):
            raise IndexError("Truncated varint in buffer")
        b = data[idx]
        idx += 1
        res |= (b & 0x7F) << shift
        if not (b & 0x80):
            break
        shift += 7
        if shift >= 70:
            raise ValueError("Varint exceeds 64-bit bounds")
    return res, idx


def zigzag_encode(n: int) -> int:
    """ZigZag encode signed integers: 0->0, -1->1, 1->2, -2->3, 2->4."""
    return (n << 1) ^ (n >> 63) if n < 0 else (n << 1)


def zigzag_decode(n: int) -> int:
    """ZigZag decode unsigned varint back to signed integer."""
    return (n >> 1) ^ -(n & 1)


def make_tag(field_number: int, wire_type: WireType) -> int:
    """Compute Protobuf tag: (field_number << 3) | wire_type."""
    if field_number <= 0:
        raise ValueError("Field numbers must be strictly positive")
    return (field_number << 3) | int(wire_type)


def _empty_fields() -> dict[int, Any]:
    return {}


def _empty_unknown() -> dict[int, list[tuple[WireType, bytes]]]:
    return {}


@dataclass
class ProtobufMessage:
    """Protobuf message demonstrating Tag-Length-Value (TLV) and unknown field preservation."""

    fields: dict[int, Any] = field(default_factory=_empty_fields)
    unknown_fields: dict[int, list[tuple[WireType, bytes]]] = field(default_factory=_empty_unknown)

    def encode(self) -> bytes:
        out = bytearray()
        # Known fields
        for field_num, val in sorted(self.fields.items()):
            if isinstance(val, int):
                out.extend(encode_varint(make_tag(field_num, WireType.VARINT)))
                out.extend(encode_varint(val))
            elif isinstance(val, str):
                raw = val.encode("utf-8")
                out.extend(encode_varint(make_tag(field_num, WireType.LENGTH_DELIMITED)))
                out.extend(encode_varint(len(raw)))
                out.extend(raw)
            elif isinstance(val, bytes):
                out.extend(encode_varint(make_tag(field_num, WireType.LENGTH_DELIMITED)))
                out.extend(encode_varint(len(val)))
                out.extend(val)
        # Unknown fields preserved from previous parses
        for field_num, entries in sorted(self.unknown_fields.items()):
            for wtype, raw_bytes in entries:
                out.extend(encode_varint(make_tag(field_num, wtype)))
                if wtype == WireType.VARINT:
                    out.extend(raw_bytes)
                elif wtype == WireType.LENGTH_DELIMITED:
                    out.extend(encode_varint(len(raw_bytes)))
                    out.extend(raw_bytes)
        return bytes(out)

    @classmethod
    def decode(cls, data: bytes, known_schema: dict[int, tuple[str, WireType]]) -> ProtobufMessage:
        msg = cls()
        offset = 0
        while offset < len(data):
            tag_val, offset = decode_varint(data, offset)
            field_num = tag_val >> 3
            wire_type = WireType(tag_val & 0x07)

            if wire_type == WireType.VARINT:
                val, offset = decode_varint(data, offset)
                if field_num in known_schema and known_schema[field_num][1] == WireType.VARINT:
                    msg.fields[field_num] = val
                else:
                    msg.unknown_fields.setdefault(field_num, []).append(
                        (wire_type, encode_varint(val))
                    )
            elif wire_type == WireType.LENGTH_DELIMITED:
                length, offset = decode_varint(data, offset)
                raw_payload = data[offset : offset + length]
                offset += length
                is_known_len = (
                    field_num in known_schema
                    and known_schema[field_num][1] == WireType.LENGTH_DELIMITED
                )
                if is_known_len:
                    type_str = known_schema[field_num][0]
                    if type_str == "string":
                        msg.fields[field_num] = raw_payload.decode("utf-8")
                    else:
                        msg.fields[field_num] = raw_payload
                else:
                    msg.unknown_fields.setdefault(field_num, []).append((wire_type, raw_payload))
            else:
                raise NotImplementedError(f"Unsupported wire type {wire_type}")
        return msg


# -----------------------------------------------------------------------------
# 5. gRPC over HTTP/2 Message Framing & Status Protocol
# -----------------------------------------------------------------------------


class GRPCStatusCode(enum.IntEnum):
    """The 17 canonical gRPC status codes (grpc/grpc doc/statuscodes.md)."""

    OK = 0
    CANCELLED = 1
    UNKNOWN = 2
    INVALID_ARGUMENT = 3
    DEADLINE_EXCEEDED = 4
    NOT_FOUND = 5
    ALREADY_EXISTS = 6
    PERMISSION_DENIED = 7
    RESOURCE_EXHAUSTED = 8
    FAILED_PRECONDITION = 9
    ABORTED = 10
    OUT_OF_RANGE = 11
    UNIMPLEMENTED = 12
    INTERNAL = 13
    UNAVAILABLE = 14
    DATA_LOSS = 15
    UNAUTHENTICATED = 16


def encode_grpc_frame(payload: bytes, compressed: bool = False) -> bytes:
    """Encode a gRPC length-prefixed frame: 1 byte flag + 4 bytes big-endian length."""
    flag = 1 if compressed else 0
    header = struct.pack(">BI", flag, len(payload))
    return header + payload


def decode_grpc_frame(data: bytes) -> tuple[bool, bytes, bytes]:
    """Decode a gRPC length-prefixed frame. Returns (compressed, payload, remaining_data)."""
    if len(data) < 5:
        raise ValueError(f"Incomplete gRPC frame header: expected 5 bytes, got {len(data)}")
    flag, length = struct.unpack_from(">BI", data, 0)
    if len(data) < 5 + length:
        err_msg = f"Incomplete gRPC message payload: expected {length} bytes, got {len(data) - 5}"
        raise ValueError(err_msg)
    payload = data[5 : 5 + length]
    remaining = data[5 + length :]
    return (flag == 1), payload, remaining


# -----------------------------------------------------------------------------
# 6. Cross-Generational Comparison Metric
# -----------------------------------------------------------------------------


@dataclass(frozen=True)
class SerializedSizes:
    """Size comparison for representing an identical domain payload across protocols."""

    corba_cdr_bytes: int
    xmlrpc_bytes: int
    soap11_bytes: int
    soap12_bytes: int
    protobuf_bytes: int
    grpc_framed_protobuf_bytes: int


def compare_user_status_payload(user_id: int, status: str) -> SerializedSizes:
    """Serialize the same domain payload: {user_id: int, status: str} in all 4 formats."""
    # 1. CORBA CDR
    cdr = CDRBuffer(CDRByteOrder.BIG_ENDIAN)
    cdr.write_ulong(user_id)
    cdr.write_string(status)
    # Add GIOP 1.2 12-byte header
    giop_header = GIOPHeader(
        magic=GIOP_MAGIC,
        major=1,
        minor=2,
        flags=0,
        message_type=GIOPMessageType.REQUEST,
        message_size=len(cdr.data),
    )
    corba_total = len(giop_header.encode()) + len(cdr.data)

    # 2. XML-RPC
    xmlrpc_str = encode_xmlrpc_call("UpdateUserStatus", [user_id, status])
    xmlrpc_bytes = len(xmlrpc_str.encode("utf-8"))

    # 3. SOAP 1.1
    soap11_body = f"<userId>{user_id}</userId><status>{status}</status>"
    soap11_str = encode_soap11_request("UpdateUserStatus", soap11_body)
    soap11_bytes = len(soap11_str.encode("utf-8"))

    # 4. SOAP 1.2
    soap12_str = (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<soap:Envelope xmlns:soap="http://www.w3.org/2003/05/soap-envelope" '
        'xmlns:api="http://example.com/api">\n'
        "  <soap:Body>\n"
        "    <api:UpdateUserStatus>\n"
        f"      <api:userId>{user_id}</api:userId>\n"
        f"      <api:status>{status}</api:status>\n"
        "    </api:UpdateUserStatus>\n"
        "  </soap:Body>\n"
        "</soap:Envelope>"
    )
    soap12_bytes = len(soap12_str.encode("utf-8"))

    # 5. Protobuf
    proto = ProtobufMessage(fields={1: user_id, 2: status})
    proto_raw = proto.encode()
    proto_bytes = len(proto_raw)

    # 6. gRPC framed
    grpc_framed = encode_grpc_frame(proto_raw)
    grpc_bytes = len(grpc_framed)

    return SerializedSizes(
        corba_cdr_bytes=corba_total,
        xmlrpc_bytes=xmlrpc_bytes,
        soap11_bytes=soap11_bytes,
        soap12_bytes=soap12_bytes,
        protobuf_bytes=proto_bytes,
        grpc_framed_protobuf_bytes=grpc_bytes,
    )
