import Foundation

@main
struct IdentityStudioChecks {
    static func main() throws {
        // 1. Every single identity document kind generates 100% officially valid IDs
        for kind in IdentityDocumentKind.allCases {
            let batch = IdentityDataEngine.generateIdentities(
                kind: kind,
                provinceCode: "440000",
                cityCode: "440300",
                districtCode: "440305",
                gender: .random,
                minAge: 20,
                maxAge: 50,
                formatted: true,
                count: 20
            )
            precondition(batch.count == 20, "\(kind): expected 20 records")
            for record in batch {
                precondition(record.verified, "\(kind) generated unverified number: \(record.number)")
                let report = IdentityDataEngine.validateAny(record.number)
                precondition(report.isValid, "\(kind) failed validateAny for \(record.number): \(report.summary)")
            }
        }
        print("PASS all_15_identity_types_official_checksums (300/300)")

        // 2. Mainland region binding + gender parity
        let maleIDs = IdentityDataEngine.generateIdentities(
            kind: .chinaMainlandID,
            provinceCode: "440000",
            cityCode: "440300",
            districtCode: "440305",
            gender: .male,
            count: 15
        )
        for rec in maleIDs {
            precondition(rec.number.hasPrefix("440305"), "Mainland ID must use selected district code 440305, got \(rec.number)")
            let seqDigit = Array(rec.number)[16].wholeNumberValue!
            precondition(seqDigit % 2 == 1, "Male Mainland ID 17th digit must be odd: \(rec.number)")
            precondition(IdentityDataEngine.validateGB11643ID(rec.number), "Mainland ID must pass GB 11643-1999")
        }
        let femaleIDs = IdentityDataEngine.generateIdentities(
            kind: .chinaMainlandID,
            provinceCode: "330000",
            cityCode: "330100",
            districtCode: "330106",
            gender: .female,
            count: 15
        )
        for rec in femaleIDs {
            precondition(rec.number.hasPrefix("330106"), "Mainland ID must use selected district code 330106, got \(rec.number)")
            let seqDigit = Array(rec.number)[16].wholeNumberValue!
            precondition(seqDigit % 2 == 0, "Female Mainland ID 17th digit must be even: \(rec.number)")
        }
        print("PASS mainland_region_binding_and_gender_parity")

        // 3. Company generation strictly bound to province/city/district + GB 32100-2015 MOD-31 USCC
        let companies = IdentityDataEngine.generateCompanies(
            provinceCode: "440000",
            cityCode: "440300",
            districtCode: "440305",
            industry: .tech,
            count: 20
        )
        for corp in companies {
            precondition(corp.name.hasPrefix("深圳"), "Company name should reflect selected city: \(corp.name)")
            precondition(corp.registeredAddress.hasPrefix("广东省深圳市南山区"), "Registered address mismatch: \(corp.registeredAddress)")
            precondition(corp.phone.hasPrefix("0755-"), "Phone area code mismatch: \(corp.phone)")
            precondition(corp.uscc.count == 18 && String(Array(corp.uscc)[2...7]) == "440305", "USCC must embed district code 440305: \(corp.uscc)")
            precondition(corp.usccVerified && IdentityDataEngine.validateUSCC(corp.uscc), "USCC must pass GB 32100-2015 MOD-31: \(corp.uscc)")
            precondition(IdentityDataEngine.validateAny(corp.uscc).isValid, "validateAny must accept generated USCC: \(corp.uscc)")
        }
        print("PASS company_region_binding_and_uscc_mod31 (20/20)")

        // 4. Address generation strictly bound to province/city/district + postal/area codes
        let addresses = IdentityDataEngine.generateAddresses(
            provinceCode: "310000",
            cityCode: "310100",
            districtCode: "310115",
            scene: .residential,
            count: 15
        )
        for addr in addresses {
            precondition(addr.fullAddress.hasPrefix("上海市浦东新区"), "Municipality address mismatch: \(addr.fullAddress)")
            precondition(addr.postalCode == "200120", "Postal code mismatch: \(addr.postalCode)")
            precondition(addr.phoneAreaCode == "021", "Area code mismatch: \(addr.phoneAreaCode)")
            precondition(addr.mobile.count == 11 && addr.mobile.hasPrefix("1"), "Mobile format mismatch: \(addr.mobile)")
        }
        print("PASS address_region_binding_and_postal_codes (15/15)")

        // 5. Negative checksum tampering detection (mutating check digit MUST fail)
        let sampleCN = maleIDs[0].number
        let badCNCheck: Character = sampleCN.last == "X" ? "0" : "X"
        let tamperedCN = String(sampleCN.dropLast()) + String(badCNCheck)
        precondition(!IdentityDataEngine.validateGB11643ID(tamperedCN), "Tampered Mainland ID must fail")

        let sampleTW = IdentityDataEngine.generateIdentities(kind: .taiwanID, provinceCode: nil, cityCode: nil, districtCode: nil, gender: .male, count: 1)[0].number
        let badTWLast = ((sampleTW.last!.wholeNumberValue! + 1) % 10)
        precondition(!IdentityDataEngine.validateTaiwanID(String(sampleTW.dropLast()) + "\(badTWLast)"), "Tampered Taiwan ID must fail")

        let sampleHK = IdentityDataEngine.generateIdentities(kind: .hongKongID, provinceCode: nil, cityCode: nil, districtCode: nil, gender: .random, formatted: false, count: 1)[0].number
        let badHKLast: Character = sampleHK.last == "A" ? "0" : "A"
        precondition(!IdentityDataEngine.validateHKID(String(sampleHK.dropLast()) + String(badHKLast)), "Tampered HKID must fail")

        let sampleUSCC = companies[0].uscc
        let badUSCCLast: Character = sampleUSCC.last == "0" ? "1" : "0"
        precondition(!IdentityDataEngine.validateUSCC(String(sampleUSCC.dropLast()) + String(badUSCCLast)), "Tampered USCC must fail")

        let sampleJP = IdentityDataEngine.generateIdentities(kind: .japanMyNumber, provinceCode: nil, cityCode: nil, districtCode: nil, gender: .random, formatted: false, count: 1)[0].number
        let badJPLast = ((sampleJP.last!.wholeNumberValue! + 1) % 10)
        precondition(!IdentityDataEngine.validateJapanMyNumber(String(sampleJP.dropLast()) + "\(badJPLast)"), "Tampered Japan My Number must fail")

        let sampleDE = IdentityDataEngine.generateIdentities(kind: .germanyTaxID, provinceCode: nil, cityCode: nil, districtCode: nil, gender: .random, formatted: false, count: 1)[0].number
        let badDELast = ((sampleDE.last!.wholeNumberValue! + 1) % 10)
        precondition(!IdentityDataEngine.validateGermanyTaxID(String(sampleDE.dropLast()) + "\(badDELast)"), "Tampered Germany Tax ID must fail")

        precondition(!IdentityDataEngine.validateUSSSN("666-12-3456"), "Invalid SSA area 666 must fail")
        precondition(!IdentityDataEngine.validateUSSSN("900-12-3456"), "Invalid SSA area 900 must fail")
        precondition(!IdentityDataEngine.validateUKNINO("GB 12 34 56 A"), "Forbidden HMRC prefix GB must fail")

        print("PASS negative_tampering_and_forbidden_range_checks")
        print("5/5 Identity Studio checks passed")
    }
}
