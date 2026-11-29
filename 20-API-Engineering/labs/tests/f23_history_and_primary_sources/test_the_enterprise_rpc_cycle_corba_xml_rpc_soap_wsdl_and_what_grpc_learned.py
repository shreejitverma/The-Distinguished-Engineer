"""Tests for the Enterprise RPC Cycle: CORBA GIOP/CDR, XML-RPC, SOAP, and Protobuf/gRPC."""

from __future__ import annotations

import pytest

from api_labs.f23_history_and_primary_sources.enterprise_rpc_cycle import (
    CDRBuffer,
    CDRByteOrder,
    CDRReader,
    CORBAObjectReference,
    GIOPHeader,
    GIOPMessageType,
    GRPCStatusCode,
    ProtobufMessage,
    WireType,
    compare_user_status_payload,
    decode_grpc_frame,
    decode_varint,
    decode_xmlrpc_call,
    encode_grpc_frame,
    encode_soap11_request,
    encode_soap12_fault,
    encode_varint,
    encode_xmlrpc_call,
    encode_xmlrpc_fault,
    make_tag,
    zigzag_decode,
    zigzag_encode,
)


@pytest.mark.unit
def test_giop_header_encoding_and_decoding_roundtrip() -> None:
    header = GIOPHeader(
        magic=b"GIOP",
        major=1,
        minor=2,
        flags=0,  # Big-endian
        message_type=GIOPMessageType.REQUEST,
        message_size=1024,
    )
    raw = header.encode()
    assert len(raw) == 12
    assert raw[:4] == b"GIOP"
    assert raw[4:6] == b"\x01\x02"

    decoded = GIOPHeader.decode(raw)
    assert decoded.magic == b"GIOP"
    assert decoded.major == 1
    assert decoded.minor == 2
    assert decoded.flags == 0
    assert decoded.message_type == GIOPMessageType.REQUEST
    assert decoded.message_size == 1024


@pytest.mark.unit
def test_giop_little_endian_flag_handling() -> None:
    header = GIOPHeader(
        magic=b"GIOP",
        major=1,
        minor=2,
        flags=1,  # Little-endian bit set
        message_type=GIOPMessageType.REPLY,
        message_size=0x01020304,
    )
    raw = header.encode()
    assert len(raw) == 12
    # In little endian, 0x01020304 is serialized as \x04\x03\x02\x01
    assert raw[8:12] == b"\x04\x03\x02\x01"

    decoded = GIOPHeader.decode(raw)
    assert decoded.flags == 1
    assert decoded.message_size == 0x01020304
    assert decoded.message_type == GIOPMessageType.REPLY


@pytest.mark.unit
def test_cdr_alignment_and_padding_rules() -> None:
    # CDR aligns primitives to their natural size
    buf = CDRBuffer(CDRByteOrder.BIG_ENDIAN)
    # Write a 1-byte char / short (2 bytes)
    buf.write_short(7)  # offsets 0..1 (len=2)
    # Write a long (4 bytes): must align to 4-byte boundary -> 2 pad bytes added
    buf.write_long(100)  # offsets 4..7 (len=8)
    # Write a double (8 bytes): must align to 8-byte boundary -> already aligned (len=8)
    buf.write_double(3.14159)  # offsets 8..15 (len=16)

    data = buf.data
    assert len(data) == 16
    # Pad bytes at index 2 and 3 must be 0
    assert data[2:4] == b"\x00\x00"

    reader = CDRReader(data, byte_order=CDRByteOrder.BIG_ENDIAN)
    assert reader.read_short() == 7
    assert reader.read_long() == 100
    assert abs(reader.read_double() - 3.14159) < 1e-5


@pytest.mark.unit
def test_cdr_string_serialization_with_null_terminator() -> None:
    buf = CDRBuffer(CDRByteOrder.BIG_ENDIAN)
    buf.write_string("CORBA")
    # Length of "CORBA" + null = 6 bytes. 4-byte ulong length prefix = 4 bytes. Total = 10 bytes.
    data = buf.data
    assert len(data) == 10
    reader = CDRReader(data, byte_order=CDRByteOrder.BIG_ENDIAN)
    val = reader.read_string()
    assert val == "CORBA"


@pytest.mark.unit
def test_corba_ior_location_transparency_trap() -> None:
    # Waldo et al. 1994: pretending an object reference is local causes partial failure traps
    ref = CORBAObjectReference(
        type_id="IDL:Warehouse/OrderProcessor:1.0",
        host="10.0.0.42",
        port=1050,
        object_key=b"\x01\x02\x03\x04",
    )
    assert not ref.is_local("10.0.0.43", 1050)
    assert ref.is_local("10.0.0.42", 1050)


@pytest.mark.unit
def test_xmlrpc_request_serialization_and_deserialization() -> None:
    method = "CalculateTax"
    params = [1000, 0.0825, "NY", {"exempt": False}]
    xml_payload = encode_xmlrpc_call(method, params)

    assert "<methodCall>" in xml_payload
    assert "<methodName>CalculateTax</methodName>" in xml_payload
    assert "<int>1000</int>" in xml_payload
    assert "<double>0.0825</double>" in xml_payload
    assert "<string>NY</string>" in xml_payload
    assert "<name>exempt</name>" in xml_payload
    assert "<boolean>0</boolean>" in xml_payload

    decoded_method, decoded_params = decode_xmlrpc_call(xml_payload)
    assert decoded_method == method
    assert decoded_params[0] == 1000
    assert abs(decoded_params[1] - 0.0825) < 1e-6
    assert decoded_params[2] == "NY"
    assert decoded_params[3] == {"exempt": False}


@pytest.mark.unit
def test_xmlrpc_fault_structure() -> None:
    fault_xml = encode_xmlrpc_fault(404, "EntityNotFound")
    assert "<fault>" in fault_xml
    assert "<name>faultCode</name>" in fault_xml
    assert "<int>404</int>" in fault_xml
    assert "<name>faultString</name>" in fault_xml
    assert "<string>EntityNotFound</string>" in fault_xml


@pytest.mark.unit
def test_soap11_and_soap12_envelopes() -> None:
    soap11 = encode_soap11_request("GetAccount", "<accountId>98765</accountId>")
    assert "http://schemas.xmlsoap.org/soap/envelope/" in soap11
    assert "<api:GetAccount>" in soap11
    assert "<accountId>98765</accountId>" in soap11

    soap12_fault = encode_soap12_fault("Receiver", "Internal processing error")
    assert "http://www.w3.org/2003/05/soap-envelope" in soap12_fault
    assert "<soap:Value>soap:Receiver</soap:Value>" in soap12_fault
    assert "Internal processing error" in soap12_fault


@pytest.mark.unit
def test_protobuf_varint_and_zigzag_invariants() -> None:
    # 0 encodes to 1 byte 0x00
    assert encode_varint(0) == b"\x00"
    assert decode_varint(b"\x00")[0] == 0

    # 127 encodes to 1 byte 0x7F
    assert encode_varint(127) == b"\x7f"
    assert decode_varint(b"\x7f")[0] == 127

    # 128 encodes to 2 bytes 0x80 0x01
    assert encode_varint(128) == b"\x80\x01"
    assert decode_varint(b"\x80\x01")[0] == 128

    # 300 encodes to 0xAC 0x02
    assert encode_varint(300) == b"\xac\x02"
    assert decode_varint(b"\xac\x02")[0] == 300

    # ZigZag encoding
    assert zigzag_encode(0) == 0
    assert zigzag_encode(-1) == 1
    assert zigzag_encode(1) == 2
    assert zigzag_encode(-2) == 3
    assert zigzag_encode(2) == 4

    for test_val in [-1000, -1, 0, 1, 42, 999999]:
        assert zigzag_decode(zigzag_encode(test_val)) == test_val


@pytest.mark.unit
def test_protobuf_tlv_unknown_field_preservation() -> None:
    # Server sends message with fields 1 (user_id), 2 (name), and 3 (newly introduced status tag)
    wire = bytearray()
    # Field 1 (int): tag (1 << 3) | 0 = 8
    wire.extend(encode_varint(make_tag(1, WireType.VARINT)))
    wire.extend(encode_varint(42))
    # Field 2 (string): tag (2 << 3) | 2 = 18
    wire.extend(encode_varint(make_tag(2, WireType.LENGTH_DELIMITED)))
    wire.extend(encode_varint(len("Alice")))
    wire.extend(b"Alice")
    # Field 3 (new enum/int): tag (3 << 3) | 0 = 24
    wire.extend(encode_varint(make_tag(3, WireType.VARINT)))
    wire.extend(encode_varint(1))

    # Client only knows fields 1 and 2
    client_schema = {
        1: ("int", WireType.VARINT),
        2: ("string", WireType.LENGTH_DELIMITED),
    }
    client_msg = ProtobufMessage.decode(bytes(wire), known_schema=client_schema)

    assert client_msg.fields[1] == 42
    assert client_msg.fields[2] == "Alice"
    # Unknown field 3 was preserved!
    assert 3 in client_msg.unknown_fields
    assert client_msg.unknown_fields[3] == [(WireType.VARINT, encode_varint(1))]

    # When client re-serializes, field 3 is emitted without data loss
    re_encoded = client_msg.encode()
    assert re_encoded == bytes(wire)


@pytest.mark.unit
def test_grpc_length_prefixed_framing() -> None:
    payload = b"Hello gRPC"
    frame = encode_grpc_frame(payload, compressed=False)
    assert len(frame) == 5 + len(payload)
    # First byte is compressed flag (0)
    assert frame[0] == 0
    # Next 4 bytes is length in big-endian uint32
    assert frame[1:5] == b"\x00\x00\x00\n"

    compressed, decoded_payload, remaining = decode_grpc_frame(frame)
    assert not compressed
    assert decoded_payload == payload
    assert remaining == b""


@pytest.mark.unit
def test_grpc_status_code_taxonomy() -> None:
    assert int(GRPCStatusCode.OK) == 0
    assert int(GRPCStatusCode.CANCELLED) == 1
    assert int(GRPCStatusCode.DEADLINE_EXCEEDED) == 4
    assert int(GRPCStatusCode.NOT_FOUND) == 5
    assert int(GRPCStatusCode.UNAVAILABLE) == 14


@pytest.mark.unit
def test_cross_generational_payload_size_comparison() -> None:
    # Comparing wire sizes for {"user_id": 1001, "status": "ACTIVE"}
    sizes = compare_user_status_payload(1001, "ACTIVE")

    # Protobuf is drastically smaller than XML-RPC and SOAP
    assert sizes.protobuf_bytes < sizes.corba_cdr_bytes
    assert sizes.protobuf_bytes < sizes.xmlrpc_bytes
    assert sizes.protobuf_bytes < sizes.soap11_bytes
    assert sizes.protobuf_bytes < sizes.soap12_bytes

    # Exact numbers verify the enterprise bloat
    # Protobuf is 11 bytes, gRPC framed is 16 bytes
    # XML-RPC is 181 bytes, SOAP 1.1 is 331 bytes, SOAP 1.2 is 317 bytes
    assert sizes.protobuf_bytes == 11
    assert sizes.grpc_framed_protobuf_bytes == 16
    assert sizes.corba_cdr_bytes == 27
    assert sizes.xmlrpc_bytes == 181
    assert sizes.soap11_bytes == 331
    assert sizes.soap12_bytes == 317
