import Foundation

public enum ProxyProtocol: String, Codable, Sendable, CaseIterable, Identifiable {
    case ss
    case vmess
    case trojan
    case hysteria2
    case tuicV5 = "tuic-v5"
    case vless
    case anytls
    case snell
    case socks5
    case socks5TLS = "socks5-tls"
    case http
    case https
    case unsupported

    public var id: String { rawValue }
}

public enum ProxyTransportType: String, Codable, Sendable, CaseIterable, Identifiable {
    case tcp
    case ws
    case httpUpgrade
    case grpc
    case xhttp

    public var id: String { rawValue }
}

public struct ProxyTransport: Codable, Sendable, Equatable, Hashable {
    public var type: ProxyTransportType
    public var host: String?
    public var path: String?
    public var serviceName: String?
    public var headers: [String: String]
    public var mode: String?

    public static var `default`: ProxyTransport {
        ProxyTransport()
    }

    public init(
        type: ProxyTransportType = .tcp,
        host: String? = nil,
        path: String? = nil,
        serviceName: String? = nil,
        headers: [String: String] = [:],
        mode: String? = nil
    ) {
        self.type = type
        self.host = host
        self.path = path
        self.serviceName = serviceName
        self.headers = headers
        self.mode = mode
    }
}

public struct ProxyTLSConfig: Codable, Sendable, Equatable, Hashable {
    public var enabled: Bool
    public var sni: String?
    public var skipCertVerify: Bool
    public var alpn: [String]
    public var clientFingerprint: String?
    public var realityPublicKey: String?
    public var realityShortID: String?

    public static let disabled = ProxyTLSConfig()

    public init(
        enabled: Bool = false,
        sni: String? = nil,
        skipCertVerify: Bool = false,
        alpn: [String] = [],
        clientFingerprint: String? = nil,
        realityPublicKey: String? = nil,
        realityShortID: String? = nil
    ) {
        self.enabled = enabled
        self.sni = sni
        self.skipCertVerify = skipCertVerify
        self.alpn = alpn
        self.clientFingerprint = clientFingerprint
        self.realityPublicKey = realityPublicKey
        self.realityShortID = realityShortID
    }
}

public struct ProxyNode: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: UUID
    public var sourceID: UUID
    public var groupName: String
    public var sourceOrder: Int
    public var originalName: String
    public var protocolType: ProxyProtocol
    public var host: String
    public var port: Int
    public var password: String?
    public var username: String?
    public var cipher: String?
    public var obfs: String?
    public var obfsHost: String?
    public var obfsURI: String?
    public var obfsPassword: String?
    public var vmessAEAD: Bool?
    public var alterID: Int?
    public var flow: String?
    public var downloadBandwidthMbps: Double?
    public var portHopping: String?
    public var portHoppingInterval: Int?
    public var snellVersion: Int?
    public var snellMode: String?
    public var reuse: Bool?
    public var udpRelay: Bool?
    public var tfo: Bool?
    public var tls: ProxyTLSConfig
    public var transport: ProxyTransport
    public var shadowTLSPassword: String?
    public var shadowTLSVersion: Int?
    public var shadowTLSSNI: String?
    public var underlyingProxy: String?
    public var unsupportedReason: String?
    public var warnings: [String]
    public var ipVersion: String?
    public var packetEncoding: String?
    public var realitySupportX25519MLKEM768: Bool?

    public init(
        id: UUID = UUID(),
        sourceID: UUID,
        groupName: String,
        sourceOrder: Int = 0,
        originalName: String,
        protocolType: ProxyProtocol,
        host: String,
        port: Int,
        password: String? = nil,
        username: String? = nil,
        cipher: String? = nil,
        obfs: String? = nil,
        obfsHost: String? = nil,
        obfsURI: String? = nil,
        obfsPassword: String? = nil,
        vmessAEAD: Bool? = nil,
        alterID: Int? = nil,
        flow: String? = nil,
        downloadBandwidthMbps: Double? = nil,
        portHopping: String? = nil,
        portHoppingInterval: Int? = nil,
        snellVersion: Int? = nil,
        snellMode: String? = nil,
        reuse: Bool? = nil,
        udpRelay: Bool? = nil,
        tfo: Bool? = nil,
        tls: ProxyTLSConfig = .disabled,
        transport: ProxyTransport = .default,
        shadowTLSPassword: String? = nil,
        shadowTLSVersion: Int? = nil,
        shadowTLSSNI: String? = nil,
        underlyingProxy: String? = nil,
        unsupportedReason: String? = nil,
        warnings: [String] = [],
        ipVersion: String? = nil,
        packetEncoding: String? = nil,
        realitySupportX25519MLKEM768: Bool? = nil
    ) {
        self.id = id
        self.sourceID = sourceID
        self.groupName = groupName
        self.sourceOrder = sourceOrder
        self.originalName = originalName
        self.protocolType = protocolType
        self.host = host
        self.port = port
        self.password = password
        self.username = username
        self.cipher = cipher
        self.obfs = obfs
        self.obfsHost = obfsHost
        self.obfsURI = obfsURI
        self.obfsPassword = obfsPassword
        self.vmessAEAD = vmessAEAD
        self.alterID = alterID
        self.flow = flow
        self.downloadBandwidthMbps = downloadBandwidthMbps
        self.portHopping = portHopping
        self.portHoppingInterval = portHoppingInterval
        self.snellVersion = snellVersion
        self.snellMode = snellMode
        self.reuse = reuse
        self.udpRelay = udpRelay
        self.tfo = tfo
        self.tls = tls
        self.transport = transport
        self.shadowTLSPassword = shadowTLSPassword
        self.shadowTLSVersion = shadowTLSVersion
        self.shadowTLSSNI = shadowTLSSNI
        self.underlyingProxy = underlyingProxy
        self.unsupportedReason = unsupportedReason
        self.warnings = warnings
        self.ipVersion = ipVersion
        self.packetEncoding = packetEncoding
        self.realitySupportX25519MLKEM768 = realitySupportX25519MLKEM768
    }
}
