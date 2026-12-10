import Foundation

public enum ChainID {
    
    public static let bitcoin = "c6d0c728-2624-429b-8e0d-d9d19b6592fa"
    public static let lightning = "59c09123-95cc-3ffd-a659-0f9169074cee"
    public static let pearl = "e1bf305c-0d49-397d-85bd-55b9eaadafba"
    
    public static let solana = "64692c23-8971-4cf4-84a7-4dd1271dd887"
    public static let litecoin = "76c802a2-7c88-447f-a93e-c29c9e5dd9c8"
    public static let dogecoin = "6770a1e5-6086-44d5-b60f-545f9d9e8ffd"
    public static let monero = "05c5ac01-31f9-4a69-aa8a-ab796de1d041"
    public static let dash = "6472e7e3-75fd-48b6-b1dc-28d294ee1476"
    public static let eos = "6cfe566e-4aad-470b-8c9a-2fd35b49c68d"
    public static let tron = "25dabac5-056a-48ff-b9f9-f67395dc407c"
    public static let avalancheXChain = "cbc77539-0a20-4666-8c8a-4ded62b36f0a"
    public static let bnbBeaconChain = "17f78d7c-ed96-40ff-980c-5dc62fecbc85"
    public static let bitShares = "05891083-63d2-4f3d-bfbe-d14d7fb9b25a"
    public static let mvm = "a0ffd769-5850-4b48-9651-d2ae44a3e64d"
    public static let ripple = "23dfb5a5-5d7b-48b6-905f-3970e3176e27"
    public static let mobilecoin = "eea900a8-b327-488c-8d8d-1428702fe240"
    public static let ton = "ef660437-d915-4e27-ad3f-632bfb6ba0ee"
    
    // EVM
    public static let ethereum = "43d61dcd-e413-450d-80b8-101d5e903357"
    public static let polygon = "b7938396-3f94-4e0a-9179-d3440718156f"
    public static let bnbSmartChain = "1949e683-6a08-49e2-b087-d6b72398588f"
    public static let base = "3fb612c5-6844-3979-ae4a-5a84e79da870"
    public static let arbitrumOne = "8c590110-1abc-3697-84f2-05214e6516aa"
    public static let opMainnet = "60360611-370c-3b69-9826-b13db93f6aba"
    public static let avalancheCChain = "1f67ac58-87ba-3571-9781-e9413c046f34"
    public static let hyperEVM = "36d23d9e-bf4e-3ede-a12d-26f1f1f9fd2f"
    public static let xLayer = "37f5a4d1-905f-3b34-8291-c37438c7dcfc"
    public static let robinhood = "b304e03d-d004-3102-875b-8266f8407a1a"
    public static let arc = "3f42cb95-274e-366b-9ab7-e1528d929a06"
    
    public static let evmChainIDs: Set<String> = [
        ethereum, polygon, bnbSmartChain, base, arbitrumOne, opMainnet,
        avalancheCChain, hyperEVM, xLayer, robinhood, arc,
    ]
    
}
