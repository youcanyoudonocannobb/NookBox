import Foundation

// MARK: - Administrative Division Data (GB/T 2260)

struct ChinaDistrict: Identifiable, Hashable, Sendable {
    let code: String       // Authentic 6-digit GB/T 2260 code
    let name: String
    let postalCode: String
    var id: String { "\(code)-\(name)" }
}

struct ChinaCity: Identifiable, Hashable, Sendable {
    let code: String
    let name: String
    let areaCode: String
    let districts: [ChinaDistrict]
    var id: String { code }
}

struct ChinaProvince: Identifiable, Hashable, Sendable {
    let code: String
    let name: String
    let shortPrefix: String
    let isMunicipality: Bool
    let isSpecialRegion: Bool
    let cities: [ChinaCity]
    var id: String { code }
}

struct SelectedChinaRegion: Hashable, Sendable {
    let province: ChinaProvince
    let city: ChinaCity
    let district: ChinaDistrict

    var fullPrefix: String {
        if province.isMunicipality || province.isSpecialRegion {
            return "\(province.name)\(district.name)"
        }
        return "\(province.name)\(city.name)\(district.name)"
    }

    var companyCityPrefix: String {
        if province.isMunicipality || province.isSpecialRegion {
            return province.shortPrefix
        }
        let cleanCity = city.name
            .replacingOccurrences(of: "市", with: "")
            .replacingOccurrences(of: "地区", with: "")
            .replacingOccurrences(of: "自治州", with: "")
        return cleanCity.isEmpty ? province.shortPrefix : cleanCity
    }
}

enum ChinaRegionDatabase {
    static let provinces: [ChinaProvince] = [
        ChinaProvince(code: "110000", name: "北京市", shortPrefix: "北京", isMunicipality: true, isSpecialRegion: false, cities: [
            ChinaCity(code: "110100", name: "北京市", areaCode: "010", districts: [
                .init(code: "110101", name: "东城区", postalCode: "100010"),
                .init(code: "110102", name: "西城区", postalCode: "100032"),
                .init(code: "110105", name: "朝阳区", postalCode: "100020"),
                .init(code: "110106", name: "丰台区", postalCode: "100071"),
                .init(code: "110107", name: "石景山区", postalCode: "100043"),
                .init(code: "110108", name: "海淀区", postalCode: "100080"),
                .init(code: "110112", name: "通州区", postalCode: "101100"),
                .init(code: "110113", name: "顺义区", postalCode: "101300"),
                .init(code: "110114", name: "昌平区", postalCode: "102200"),
                .init(code: "110115", name: "大兴区", postalCode: "102600"),
            ])
        ]),
        ChinaProvince(code: "120000", name: "天津市", shortPrefix: "天津", isMunicipality: true, isSpecialRegion: false, cities: [
            ChinaCity(code: "120100", name: "天津市", areaCode: "022", districts: [
                .init(code: "120101", name: "和平区", postalCode: "300041"),
                .init(code: "120103", name: "河西区", postalCode: "300202"),
                .init(code: "120104", name: "南开区", postalCode: "300100"),
                .init(code: "120116", name: "滨海新区", postalCode: "300450"),
            ])
        ]),
        ChinaProvince(code: "130000", name: "河北省", shortPrefix: "河北", isMunicipality: false, isSpecialRegion: false, cities: [
            ChinaCity(code: "130100", name: "石家庄市", areaCode: "0311", districts: [
                .init(code: "130102", name: "长安区", postalCode: "050011"),
                .init(code: "130104", name: "桥西区", postalCode: "050051"),
                .init(code: "130108", name: "裕华区", postalCode: "050031"),
            ]),
            ChinaCity(code: "130200", name: "唐山市", areaCode: "0315", districts: [
                .init(code: "130202", name: "路南区", postalCode: "063000"),
                .init(code: "130203", name: "路北区", postalCode: "063000"),
            ]),
            ChinaCity(code: "130600", name: "保定市", areaCode: "0312", districts: [
                .init(code: "130602", name: "竞秀区", postalCode: "071051"),
                .init(code: "130606", name: "莲池区", postalCode: "071000"),
            ]),
        ]),
        ChinaProvince(code: "140000", name: "山西省", shortPrefix: "山西", isMunicipality: false, isSpecialRegion: false, cities: [
            ChinaCity(code: "140100", name: "太原市", areaCode: "0351", districts: [
                .init(code: "140105", name: "小店区", postalCode: "030032"),
                .init(code: "140106", name: "迎泽区", postalCode: "030001"),
                .init(code: "140107", name: "杏花岭区", postalCode: "030009"),
            ]),
            ChinaCity(code: "140200", name: "大同市", areaCode: "0352", districts: [
                .init(code: "140213", name: "平城区", postalCode: "037008"),
                .init(code: "140214", name: "云冈区", postalCode: "037001"),
            ]),
        ]),
        ChinaProvince(code: "150000", name: "内蒙古自治区", shortPrefix: "内蒙古", isMunicipality: false, isSpecialRegion: false, cities: [
            ChinaCity(code: "150100", name: "呼和浩特市", areaCode: "0471", districts: [
                .init(code: "150102", name: "新城区", postalCode: "010010"),
                .init(code: "150105", name: "赛罕区", postalCode: "010020"),
            ]),
            ChinaCity(code: "150200", name: "包头市", areaCode: "0472", districts: [
                .init(code: "150203", name: "昆都仑区", postalCode: "014010"),
                .init(code: "150204", name: "青山区", postalCode: "014030"),
            ]),
        ]),
        ChinaProvince(code: "210000", name: "辽宁省", shortPrefix: "辽宁", isMunicipality: false, isSpecialRegion: false, cities: [
            ChinaCity(code: "210100", name: "沈阳市", areaCode: "024", districts: [
                .init(code: "210102", name: "和平区", postalCode: "110001"),
                .init(code: "210103", name: "沈河区", postalCode: "110013"),
                .init(code: "210112", name: "浑南区", postalCode: "110179"),
            ]),
            ChinaCity(code: "210200", name: "大连市", areaCode: "0411", districts: [
                .init(code: "210202", name: "中山区", postalCode: "116001"),
                .init(code: "210204", name: "沙河口区", postalCode: "116021"),
                .init(code: "210211", name: "甘井子区", postalCode: "116033"),
            ]),
        ]),
        ChinaProvince(code: "220000", name: "吉林省", shortPrefix: "吉林", isMunicipality: false, isSpecialRegion: false, cities: [
            ChinaCity(code: "220100", name: "长春市", areaCode: "0431", districts: [
                .init(code: "220102", name: "南关区", postalCode: "130022"),
                .init(code: "220104", name: "朝阳区", postalCode: "130012"),
                .init(code: "220106", name: "绿园区", postalCode: "130062"),
            ]),
            ChinaCity(code: "220200", name: "吉林市", areaCode: "0432", districts: [
                .init(code: "220202", name: "昌邑区", postalCode: "132001"),
                .init(code: "220204", name: "船营区", postalCode: "132011"),
            ]),
        ]),
        ChinaProvince(code: "230000", name: "黑龙江省", shortPrefix: "黑龙江", isMunicipality: false, isSpecialRegion: false, cities: [
            ChinaCity(code: "230100", name: "哈尔滨市", areaCode: "0451", districts: [
                .init(code: "230102", name: "道里区", postalCode: "150010"),
                .init(code: "230103", name: "南岗区", postalCode: "150001"),
                .init(code: "230109", name: "松北区", postalCode: "150028"),
            ]),
            ChinaCity(code: "230600", name: "大庆市", areaCode: "0459", districts: [
                .init(code: "230602", name: "萨尔图区", postalCode: "163001"),
                .init(code: "230603", name: "龙凤区", postalCode: "163711"),
            ]),
        ]),
        ChinaProvince(code: "310000", name: "上海市", shortPrefix: "上海", isMunicipality: true, isSpecialRegion: false, cities: [
            ChinaCity(code: "310100", name: "上海市", areaCode: "021", districts: [
                .init(code: "310101", name: "黄浦区", postalCode: "200001"),
                .init(code: "310104", name: "徐汇区", postalCode: "200030"),
                .init(code: "310105", name: "长宁区", postalCode: "200050"),
                .init(code: "310106", name: "静安区", postalCode: "200040"),
                .init(code: "310107", name: "普陀区", postalCode: "200062"),
                .init(code: "310110", name: "杨浦区", postalCode: "200082"),
                .init(code: "310112", name: "闵行区", postalCode: "201100"),
                .init(code: "310115", name: "浦东新区", postalCode: "200120"),
                .init(code: "310117", name: "松江区", postalCode: "201600"),
            ])
        ]),
        ChinaProvince(code: "320000", name: "江苏省", shortPrefix: "江苏", isMunicipality: false, isSpecialRegion: false, cities: [
            ChinaCity(code: "320100", name: "南京市", areaCode: "025", districts: [
                .init(code: "320102", name: "玄武区", postalCode: "210018"),
                .init(code: "320104", name: "秦淮区", postalCode: "210001"),
                .init(code: "320105", name: "建邺区", postalCode: "210019"),
                .init(code: "320106", name: "鼓楼区", postalCode: "210009"),
                .init(code: "320115", name: "江宁区", postalCode: "211100"),
            ]),
            ChinaCity(code: "320200", name: "无锡市", areaCode: "0510", districts: [
                .init(code: "320211", name: "滨湖区", postalCode: "214072"),
                .init(code: "320213", name: "梁溪区", postalCode: "214001"),
                .init(code: "320214", name: "新吴区", postalCode: "214028"),
            ]),
            ChinaCity(code: "320500", name: "苏州市", areaCode: "0512", districts: [
                .init(code: "320505", name: "虎丘区", postalCode: "215011"),
                .init(code: "320506", name: "吴中区", postalCode: "215128"),
                .init(code: "320508", name: "姑苏区", postalCode: "215004"),
                .init(code: "320583", name: "昆山市", postalCode: "215300"),
            ]),
            ChinaCity(code: "320400", name: "常州市", areaCode: "0519", districts: [
                .init(code: "320402", name: "天宁区", postalCode: "213003"),
                .init(code: "320411", name: "新北区", postalCode: "213022"),
            ]),
        ]),
        ChinaProvince(code: "330000", name: "浙江省", shortPrefix: "浙江", isMunicipality: false, isSpecialRegion: false, cities: [
            ChinaCity(code: "330100", name: "杭州市", areaCode: "0571", districts: [
                .init(code: "330102", name: "上城区", postalCode: "310002"),
                .init(code: "330105", name: "拱墅区", postalCode: "310011"),
                .init(code: "330106", name: "西湖区", postalCode: "310012"),
                .init(code: "330108", name: "滨江区", postalCode: "310051"),
                .init(code: "330110", name: "余杭区", postalCode: "311100"),
            ]),
            ChinaCity(code: "330200", name: "宁波市", areaCode: "0574", districts: [
                .init(code: "330203", name: "海曙区", postalCode: "315000"),
                .init(code: "330212", name: "鄞州区", postalCode: "315100"),
            ]),
            ChinaCity(code: "330300", name: "温州市", areaCode: "0577", districts: [
                .init(code: "330302", name: "鹿城区", postalCode: "325000"),
                .init(code: "330304", name: "瓯海区", postalCode: "325006"),
            ]),
        ]),
        ChinaProvince(code: "340000", name: "安徽省", shortPrefix: "安徽", isMunicipality: false, isSpecialRegion: false, cities: [
            ChinaCity(code: "340100", name: "合肥市", areaCode: "0551", districts: [
                .init(code: "340102", name: "瑶海区", postalCode: "230011"),
                .init(code: "340103", name: "庐阳区", postalCode: "230001"),
                .init(code: "340104", name: "蜀山区", postalCode: "230031"),
                .init(code: "340111", name: "包河区", postalCode: "230051"),
            ]),
            ChinaCity(code: "340200", name: "芜湖市", areaCode: "0553", districts: [
                .init(code: "340202", name: "镜湖区", postalCode: "241000"),
                .init(code: "340207", name: "鸠江区", postalCode: "241009"),
            ]),
        ]),
        ChinaProvince(code: "350000", name: "福建省", shortPrefix: "福建", isMunicipality: false, isSpecialRegion: false, cities: [
            ChinaCity(code: "350100", name: "福州市", areaCode: "0591", districts: [
                .init(code: "350102", name: "鼓楼区", postalCode: "350001"),
                .init(code: "350103", name: "台江区", postalCode: "350004"),
                .init(code: "350104", name: "仓山区", postalCode: "350007"),
            ]),
            ChinaCity(code: "350200", name: "厦门市", areaCode: "0592", districts: [
                .init(code: "350203", name: "思明区", postalCode: "361001"),
                .init(code: "350206", name: "湖里区", postalCode: "361006"),
                .init(code: "350211", name: "集美区", postalCode: "361021"),
            ]),
            ChinaCity(code: "350500", name: "泉州市", areaCode: "0595", districts: [
                .init(code: "350502", name: "鲤城区", postalCode: "362000"),
                .init(code: "350503", name: "丰泽区", postalCode: "362000"),
            ]),
        ]),
        ChinaProvince(code: "360000", name: "江西省", shortPrefix: "江西", isMunicipality: false, isSpecialRegion: false, cities: [
            ChinaCity(code: "360100", name: "南昌市", areaCode: "0791", districts: [
                .init(code: "360102", name: "东湖区", postalCode: "330006"),
                .init(code: "360103", name: "西湖区", postalCode: "330009"),
                .init(code: "360113", name: "红谷滩区", postalCode: "330038"),
            ]),
            ChinaCity(code: "360700", name: "赣州市", areaCode: "0797", districts: [
                .init(code: "360702", name: "章贡区", postalCode: "341000"),
                .init(code: "360703", name: "南康区", postalCode: "341400"),
            ]),
        ]),
        ChinaProvince(code: "370000", name: "山东省", shortPrefix: "山东", isMunicipality: false, isSpecialRegion: false, cities: [
            ChinaCity(code: "370100", name: "济南市", areaCode: "0531", districts: [
                .init(code: "370102", name: "历下区", postalCode: "250013"),
                .init(code: "370103", name: "市中区", postalCode: "250001"),
                .init(code: "370112", name: "历城区", postalCode: "250100"),
            ]),
            ChinaCity(code: "370200", name: "青岛市", areaCode: "0532", districts: [
                .init(code: "370202", name: "市南区", postalCode: "266071"),
                .init(code: "370203", name: "市北区", postalCode: "266011"),
                .init(code: "370212", name: "崂山区", postalCode: "266061"),
                .init(code: "370211", name: "黄岛区", postalCode: "266500"),
            ]),
            ChinaCity(code: "370600", name: "烟台市", areaCode: "0535", districts: [
                .init(code: "370602", name: "芝罘区", postalCode: "264000"),
                .init(code: "370613", name: "莱山区", postalCode: "264003"),
            ]),
        ]),
        ChinaProvince(code: "410000", name: "河南省", shortPrefix: "河南", isMunicipality: false, isSpecialRegion: false, cities: [
            ChinaCity(code: "410100", name: "郑州市", areaCode: "0371", districts: [
                .init(code: "410102", name: "中原区", postalCode: "450007"),
                .init(code: "410103", name: "二七区", postalCode: "450052"),
                .init(code: "410105", name: "金水区", postalCode: "450003"),
            ]),
            ChinaCity(code: "410300", name: "洛阳市", areaCode: "0379", districts: [
                .init(code: "410305", name: "涧西区", postalCode: "471003"),
                .init(code: "410311", name: "洛龙区", postalCode: "471023"),
            ]),
        ]),
        ChinaProvince(code: "420000", name: "湖北省", shortPrefix: "湖北", isMunicipality: false, isSpecialRegion: false, cities: [
            ChinaCity(code: "420100", name: "武汉市", areaCode: "027", districts: [
                .init(code: "420102", name: "江岸区", postalCode: "430014"),
                .init(code: "420103", name: "江汉区", postalCode: "430022"),
                .init(code: "420106", name: "武昌区", postalCode: "430061"),
                .init(code: "420111", name: "洪山区", postalCode: "430070"),
            ]),
            ChinaCity(code: "420500", name: "宜昌市", areaCode: "0717", districts: [
                .init(code: "420502", name: "西陵区", postalCode: "443000"),
                .init(code: "420503", name: "伍家岗区", postalCode: "443001"),
            ]),
        ]),
        ChinaProvince(code: "430000", name: "湖南省", shortPrefix: "湖南", isMunicipality: false, isSpecialRegion: false, cities: [
            ChinaCity(code: "430100", name: "长沙市", areaCode: "0731", districts: [
                .init(code: "430102", name: "芙蓉区", postalCode: "410011"),
                .init(code: "430103", name: "天心区", postalCode: "410002"),
                .init(code: "430104", name: "岳麓区", postalCode: "410013"),
                .init(code: "430111", name: "雨花区", postalCode: "410014"),
            ]),
            ChinaCity(code: "430200", name: "株洲市", areaCode: "0731", districts: [
                .init(code: "430203", name: "芦淞区", postalCode: "412000"),
                .init(code: "430211", name: "天元区", postalCode: "412007"),
            ]),
        ]),
        ChinaProvince(code: "440000", name: "广东省", shortPrefix: "广东", isMunicipality: false, isSpecialRegion: false, cities: [
            ChinaCity(code: "440100", name: "广州市", areaCode: "020", districts: [
                .init(code: "440104", name: "越秀区", postalCode: "510030"),
                .init(code: "440105", name: "海珠区", postalCode: "510220"),
                .init(code: "440106", name: "天河区", postalCode: "510630"),
                .init(code: "440111", name: "白云区", postalCode: "510405"),
                .init(code: "440112", name: "黄埔区", postalCode: "510700"),
                .init(code: "440113", name: "番禺区", postalCode: "511400"),
            ]),
            ChinaCity(code: "440300", name: "深圳市", areaCode: "0755", districts: [
                .init(code: "440303", name: "罗湖区", postalCode: "518001"),
                .init(code: "440304", name: "福田区", postalCode: "518033"),
                .init(code: "440305", name: "南山区", postalCode: "518054"),
                .init(code: "440306", name: "宝安区", postalCode: "518101"),
                .init(code: "440307", name: "龙岗区", postalCode: "518172"),
                .init(code: "440309", name: "龙华区", postalCode: "518109"),
            ]),
            ChinaCity(code: "440400", name: "珠海市", areaCode: "0756", districts: [
                .init(code: "440402", name: "香洲区", postalCode: "519000"),
                .init(code: "440404", name: "金湾区", postalCode: "519090"),
            ]),
            ChinaCity(code: "440600", name: "佛山市", areaCode: "0757", districts: [
                .init(code: "440604", name: "禅城区", postalCode: "528000"),
                .init(code: "440605", name: "南海区", postalCode: "528200"),
                .init(code: "440606", name: "顺德区", postalCode: "528300"),
            ]),
            ChinaCity(code: "441900", name: "东莞市", areaCode: "0769", districts: [
                .init(code: "441900", name: "南城街道", postalCode: "523071"),
                .init(code: "441900", name: "松山湖园区", postalCode: "523808"),
            ]),
        ]),
        ChinaProvince(code: "450000", name: "广西壮族自治区", shortPrefix: "广西", isMunicipality: false, isSpecialRegion: false, cities: [
            ChinaCity(code: "450100", name: "南宁市", areaCode: "0771", districts: [
                .init(code: "450103", name: "青秀区", postalCode: "530022"),
                .init(code: "450107", name: "西乡塘区", postalCode: "530001"),
            ]),
            ChinaCity(code: "450300", name: "桂林市", areaCode: "0773", districts: [
                .init(code: "450302", name: "秀峰区", postalCode: "541001"),
                .init(code: "450305", name: "七星区", postalCode: "541004"),
            ]),
        ]),
        ChinaProvince(code: "460000", name: "海南省", shortPrefix: "海南", isMunicipality: false, isSpecialRegion: false, cities: [
            ChinaCity(code: "460100", name: "海口市", areaCode: "0898", districts: [
                .init(code: "460106", name: "龙华区", postalCode: "570105"),
                .init(code: "460108", name: "美兰区", postalCode: "570203"),
            ]),
            ChinaCity(code: "460200", name: "三亚市", areaCode: "0898", districts: [
                .init(code: "460203", name: "吉阳区", postalCode: "572022"),
                .init(code: "460204", name: "天涯区", postalCode: "572000"),
            ]),
        ]),
        ChinaProvince(code: "500000", name: "重庆市", shortPrefix: "重庆", isMunicipality: true, isSpecialRegion: false, cities: [
            ChinaCity(code: "500100", name: "重庆市", areaCode: "023", districts: [
                .init(code: "500103", name: "渝中区", postalCode: "400010"),
                .init(code: "500105", name: "江北区", postalCode: "400020"),
                .init(code: "500106", name: "沙坪坝区", postalCode: "400030"),
                .init(code: "500108", name: "南岸区", postalCode: "400060"),
                .init(code: "500112", name: "渝北区", postalCode: "401120"),
            ])
        ]),
        ChinaProvince(code: "510000", name: "四川省", shortPrefix: "四川", isMunicipality: false, isSpecialRegion: false, cities: [
            ChinaCity(code: "510100", name: "成都市", areaCode: "028", districts: [
                .init(code: "510104", name: "锦江区", postalCode: "610011"),
                .init(code: "510105", name: "青羊区", postalCode: "610031"),
                .init(code: "510107", name: "武侯区", postalCode: "610041"),
                .init(code: "510108", name: "成华区", postalCode: "610051"),
                .init(code: "510116", name: "双流区", postalCode: "610200"),
            ]),
            ChinaCity(code: "510700", name: "绵阳市", areaCode: "0816", districts: [
                .init(code: "510703", name: "涪城区", postalCode: "621000"),
                .init(code: "510704", name: "游仙区", postalCode: "621022"),
            ]),
        ]),
        ChinaProvince(code: "520000", name: "贵州省", shortPrefix: "贵州", isMunicipality: false, isSpecialRegion: false, cities: [
            ChinaCity(code: "520100", name: "贵阳市", areaCode: "0851", districts: [
                .init(code: "520102", name: "南明区", postalCode: "550002"),
                .init(code: "520103", name: "云岩区", postalCode: "550001"),
                .init(code: "520115", name: "观山湖区", postalCode: "550081"),
            ]),
        ]),
        ChinaProvince(code: "530000", name: "云南省", shortPrefix: "云南", isMunicipality: false, isSpecialRegion: false, cities: [
            ChinaCity(code: "530100", name: "昆明市", areaCode: "0871", districts: [
                .init(code: "530102", name: "五华区", postalCode: "650021"),
                .init(code: "530103", name: "盘龙区", postalCode: "650051"),
                .init(code: "530112", name: "西山区", postalCode: "650100"),
            ]),
        ]),
        ChinaProvince(code: "540000", name: "西藏自治区", shortPrefix: "西藏", isMunicipality: false, isSpecialRegion: false, cities: [
            ChinaCity(code: "540100", name: "拉萨市", areaCode: "0891", districts: [
                .init(code: "540102", name: "城关区", postalCode: "850000"),
                .init(code: "540103", name: "堆龙德庆区", postalCode: "851400"),
            ]),
        ]),
        ChinaProvince(code: "610000", name: "陕西省", shortPrefix: "陕西", isMunicipality: false, isSpecialRegion: false, cities: [
            ChinaCity(code: "610100", name: "西安市", areaCode: "029", districts: [
                .init(code: "610103", name: "碑林区", postalCode: "710001"),
                .init(code: "610104", name: "莲湖区", postalCode: "710003"),
                .init(code: "610112", name: "未央区", postalCode: "710016"),
                .init(code: "610113", name: "雁塔区", postalCode: "710061"),
            ]),
            ChinaCity(code: "610400", name: "咸阳市", areaCode: "029", districts: [
                .init(code: "610402", name: "秦都区", postalCode: "712000"),
                .init(code: "610404", name: "渭城区", postalCode: "712000"),
            ]),
        ]),
        ChinaProvince(code: "620000", name: "甘肃省", shortPrefix: "甘肃", isMunicipality: false, isSpecialRegion: false, cities: [
            ChinaCity(code: "620100", name: "兰州市", areaCode: "0931", districts: [
                .init(code: "620102", name: "城关区", postalCode: "730030"),
                .init(code: "620103", name: "七里河区", postalCode: "730050"),
            ]),
        ]),
        ChinaProvince(code: "630000", name: "青海省", shortPrefix: "青海", isMunicipality: false, isSpecialRegion: false, cities: [
            ChinaCity(code: "630100", name: "西宁市", areaCode: "0971", districts: [
                .init(code: "630102", name: "城东区", postalCode: "810007"),
                .init(code: "630104", name: "城西区", postalCode: "810008"),
            ]),
        ]),
        ChinaProvince(code: "640000", name: "宁夏回族自治区", shortPrefix: "宁夏", isMunicipality: false, isSpecialRegion: false, cities: [
            ChinaCity(code: "640100", name: "银川市", areaCode: "0951", districts: [
                .init(code: "640104", name: "兴庆区", postalCode: "750001"),
                .init(code: "640106", name: "金凤区", postalCode: "750011"),
            ]),
        ]),
        ChinaProvince(code: "650000", name: "新疆维吾尔自治区", shortPrefix: "新疆", isMunicipality: false, isSpecialRegion: false, cities: [
            ChinaCity(code: "650100", name: "乌鲁木齐市", areaCode: "0991", districts: [
                .init(code: "650102", name: "天山区", postalCode: "830002"),
                .init(code: "650103", name: "沙依巴克区", postalCode: "830000"),
                .init(code: "650104", name: "新市区", postalCode: "830011"),
            ]),
        ]),
        // 港澳台地区（用于地址、企业、居住证等省市区联动）
        ChinaProvince(code: "810000", name: "香港特别行政区", shortPrefix: "香港", isMunicipality: false, isSpecialRegion: true, cities: [
            ChinaCity(code: "810100", name: "香港岛", areaCode: "00852", districts: [
                .init(code: "810000", name: "中西区", postalCode: "999077"),
                .init(code: "810000", name: "湾仔区", postalCode: "999077"),
            ]),
            ChinaCity(code: "810200", name: "九龙", areaCode: "00852", districts: [
                .init(code: "810000", name: "油尖旺区", postalCode: "999077"),
                .init(code: "810000", name: "观塘区", postalCode: "999077"),
            ]),
            ChinaCity(code: "810300", name: "新界", areaCode: "00852", districts: [
                .init(code: "810000", name: "沙田区", postalCode: "999077"),
                .init(code: "810000", name: "荃湾区", postalCode: "999077"),
            ]),
        ]),
        ChinaProvince(code: "820000", name: "澳门特别行政区", shortPrefix: "澳门", isMunicipality: false, isSpecialRegion: true, cities: [
            ChinaCity(code: "820100", name: "澳门半岛", areaCode: "00853", districts: [
                .init(code: "820000", name: "花地玛堂区", postalCode: "999078"),
                .init(code: "820000", name: "大堂区", postalCode: "999078"),
            ]),
            ChinaCity(code: "820200", name: "离岛", areaCode: "00853", districts: [
                .init(code: "820000", name: "嘉模堂区", postalCode: "999078"),
                .init(code: "820000", name: "路氹城", postalCode: "999078"),
            ]),
        ]),
        ChinaProvince(code: "710000", name: "台湾省", shortPrefix: "台湾", isMunicipality: false, isSpecialRegion: true, cities: [
            ChinaCity(code: "710100", name: "台北市", areaCode: "00886", districts: [
                .init(code: "830000", name: "信义区", postalCode: "110"),
                .init(code: "830000", name: "大安区", postalCode: "106"),
            ]),
            ChinaCity(code: "710200", name: "新北市", areaCode: "00886", districts: [
                .init(code: "830000", name: "板桥区", postalCode: "220"),
                .init(code: "830000", name: "新店区", postalCode: "231"),
            ]),
            ChinaCity(code: "710300", name: "台中市", areaCode: "00886", districts: [
                .init(code: "830000", name: "西屯区", postalCode: "407"),
            ]),
            ChinaCity(code: "710400", name: "高雄市", areaCode: "00886", districts: [
                .init(code: "830000", name: "前镇区", postalCode: "806"),
            ]),
        ]),
    ]

    static var mainlandProvinces: [ChinaProvince] {
        provinces.filter { !$0.isSpecialRegion }
    }

    static func resolveRegion(provinceCode: String?,
                              cityCode: String?,
                              districtCode: String?,
                              mainlandOnly: Bool = false) -> SelectedChinaRegion {
        let pool = mainlandOnly ? mainlandProvinces : provinces
        let province = provinceCode.flatMap { code in pool.first(where: { $0.code == code }) }
            ?? pool.randomElement()!
        let city = cityCode.flatMap { code in province.cities.first(where: { $0.code == code }) }
            ?? province.cities.randomElement()!
        let district = districtCode.flatMap { code in city.districts.first(where: { $0.id == code || $0.code == code }) }
            ?? city.districts.randomElement()!
        return SelectedChinaRegion(province: province, city: city, district: district)
    }

    static func lookupAreaName(forSixDigitCode code: String) -> String? {
        if code == "810000" { return "香港特别行政区" }
        if code == "820000" { return "澳门特别行政区" }
        if code == "830000" { return "台湾省" }
        for province in provinces {
            for city in province.cities {
                if let district = city.districts.first(where: { $0.code == code }) {
                    return SelectedChinaRegion(province: province, city: city, district: district).fullPrefix
                }
            }
        }
        let prefix2 = String(code.prefix(2))
        if let province = provinces.first(where: { $0.code.hasPrefix(prefix2) }) {
            return province.name
        }
        return nil
    }
}

// MARK: - Identity Document Types & Options

enum IdentityDocumentGroup: String, CaseIterable, Identifiable, Sendable {
    case mainland
    case hkMoTw
    case international

    var id: String { rawValue }

    var title: String {
        switch self {
        case .mainland: return "中国大陆"
        case .hkMoTw: return "港澳台"
        case .international: return "国外证件"
        }
    }
}

enum IdentityDocumentKind: String, CaseIterable, Identifiable, Sendable {
    // Mainland
    case chinaMainlandID
    // HK / MO / TW
    case hongKongID
    case hongKongResidencePermit
    case macauID
    case macauResidencePermit
    case taiwanID
    case taiwanResidencePermit
    // International
    case chinaForeignPermanentID
    case usSSN
    case singaporeNRIC
    case japanMyNumber
    case koreaRRN
    case ukNINO
    case germanyTaxID
    case malaysiaMyKad

    var id: String { rawValue }

    var group: IdentityDocumentGroup {
        switch self {
        case .chinaMainlandID:
            return .mainland
        case .hongKongID, .hongKongResidencePermit, .macauID, .macauResidencePermit, .taiwanID, .taiwanResidencePermit:
            return .hkMoTw
        case .chinaForeignPermanentID, .usSSN, .singaporeNRIC, .japanMyNumber, .koreaRRN, .ukNINO, .germanyTaxID, .malaysiaMyKad:
            return .international
        }
    }

    var title: String {
        switch self {
        case .chinaMainlandID: return "中国大陆居民身份证"
        case .hongKongID: return "香港居民身份证 (HKID)"
        case .hongKongResidencePermit: return "香港居民居住证 (810000)"
        case .macauID: return "澳门居民身份证 (BIR)"
        case .macauResidencePermit: return "澳门居民居住证 (820000)"
        case .taiwanID: return "台湾国民身份证"
        case .taiwanResidencePermit: return "台湾居民居住证 (830000)"
        case .chinaForeignPermanentID: return "外国人永久居留身份证 (五星卡)"
        case .usSSN: return "美国社会安全号 (US SSN)"
        case .singaporeNRIC: return "新加坡身份证 (NRIC / FIN)"
        case .japanMyNumber: return "日本个人番号 (My Number)"
        case .koreaRRN: return "韩国居民登录号 (RRN)"
        case .ukNINO: return "英国国民保险号 (UK NINO)"
        case .germanyTaxID: return "德国身份税号 (Steuer-ID)"
        case .malaysiaMyKad: return "马来西亚身份证 (MyKad)"
        }
    }

    var standardLabel: String {
        switch self {
        case .chinaMainlandID, .hongKongResidencePermit, .macauResidencePermit, .taiwanResidencePermit:
            return "GB 11643-1999 · MOD 11-2"
        case .hongKongID:
            return "HKID · MOD-11"
        case .macauID:
            return "Macau BIR · 8-Digit"
        case .taiwanID:
            return "Taiwan MOI · MOD-10"
        case .chinaForeignPermanentID:
            return "2023 五星卡 18位 · MOD 11-2"
        case .usSSN:
            return "US SSA Valid Range"
        case .singaporeNRIC:
            return "SG ICA · MOD-11"
        case .japanMyNumber:
            return "Japan 12-Digit · MOD-11"
        case .koreaRRN:
            return "Korea RRN · MOD-11"
        case .ukNINO:
            return "UK HMRC Format"
        case .germanyTaxID:
            return "ISO 7064 · MOD 11,10"
        case .malaysiaMyKad:
            return "Malaysia JPN · 12-Digit"
        }
    }

    var usesMainlandRegionPicker: Bool {
        self == .chinaMainlandID || self == .chinaForeignPermanentID
    }

    static func kinds(in group: IdentityDocumentGroup) -> [IdentityDocumentKind] {
        allCases.filter { $0.group == group }
    }
}

enum IdentityGenderOption: String, CaseIterable, Identifiable, Sendable {
    case random
    case male
    case female

    var id: String { rawValue }

    var title: String {
        switch self {
        case .random: return "随机"
        case .male: return "男"
        case .female: return "女"
        }
    }
}

struct GeneratedIdentityRecord: Identifiable, Hashable, Sendable {
    let id = UUID()
    let kind: IdentityDocumentKind
    let number: String
    let regionLabel: String
    let birthDate: String?
    let genderLabel: String?
    let age: Int?
    let standardLabel: String
    let verified: Bool
    let extraNote: String?

    var jsonDictionary: [String: Any] {
        var dict: [String: Any] = [
            "type": kind.rawValue,
            "typeName": kind.title,
            "number": number,
            "region": regionLabel,
            "standard": standardLabel,
            "verified": verified,
        ]
        if let birthDate { dict["birthDate"] = birthDate }
        if let genderLabel { dict["gender"] = genderLabel }
        if let age { dict["age"] = age }
        if let extraNote { dict["note"] = extraNote }
        return dict
    }
}

struct IdentityValidationReport: Equatable, Sendable {
    let isValid: Bool
    let detectedKind: IdentityDocumentKind?
    let summary: String
    let details: [String]
}

// MARK: - Company & Address Records

enum CompanyIndustry: String, CaseIterable, Identifiable, Sendable {
    case tech
    case software
    case ecommerce
    case finance
    case medical
    case logistics
    case manufacturing
    case media

    var id: String { rawValue }

    var title: String {
        switch self {
        case .tech: return "科技信息"
        case .software: return "软件开发"
        case .ecommerce: return "电子商务"
        case .finance: return "金融咨询"
        case .medical: return "生物医药"
        case .logistics: return "供应链物流"
        case .manufacturing: return "智能制造"
        case .media: return "文化传媒"
        }
    }

    var suffixes: [String] {
        switch self {
        case .tech: return ["科技有限公司", "信息技术有限公司", "智能科技有限公司", "数字科技有限公司"]
        case .software: return ["软件科技有限公司", "网络技术有限公司", "云计算有限公司", "数据科技有限公司"]
        case .ecommerce: return ["电子商务有限公司", "网络科技有限公司", "商贸有限公司", "跨境电商有限公司"]
        case .finance: return ["信息咨询有限公司", "企业管理有限公司", "资产管理有限公司", "财务咨询有限公司"]
        case .medical: return ["生物科技有限公司", "医药科技有限公司", "医疗器械有限公司", "健康科技有限公司"]
        case .logistics: return ["供应链管理有限公司", "物流有限公司", "国际货运代理有限公司", "仓储物流有限公司"]
        case .manufacturing: return ["精密制造有限公司", "自动化设备有限公司", "新材料有限公司", "光电科技有限公司"]
        case .media: return ["文化传媒有限公司", "影视传媒有限公司", "品牌策划有限公司", "数字传媒有限公司"]
        }
    }
}

struct GeneratedCompanyRecord: Identifiable, Hashable, Sendable {
    let id = UUID()
    let name: String
    let uscc: String           // 18-char GB 32100-2015 Unified Social Credit Code
    let usccVerified: Bool
    let region: SelectedChinaRegion
    let registeredAddress: String
    let legalRepresentative: String
    let registeredCapital: String
    let establishedDate: String
    let industry: String
    let phone: String
    let bankAccount: String

    var formattedText: String {
        """
        公司名称：\(name)
        统一社会信用代码：\(uscc)
        法定代表人：\(legalRepresentative)
        注册资本：\(registeredCapital)
        成立日期：\(establishedDate)
        注册地址：\(registeredAddress)
        联系电话：\(phone)
        对公账户：\(bankAccount)
        """
    }

    var jsonDictionary: [String: Any] {
        [
            "name": name,
            "uscc": uscc,
            "usccVerified": usccVerified,
            "province": region.province.name,
            "city": region.city.name,
            "district": region.district.name,
            "areaCode": region.district.code,
            "registeredAddress": registeredAddress,
            "legalRepresentative": legalRepresentative,
            "registeredCapital": registeredCapital,
            "establishedDate": establishedDate,
            "industry": industry,
            "phone": phone,
            "bankAccount": bankAccount,
        ]
    }
}

enum AddressScene: String, CaseIterable, Identifiable, Sendable {
    case mixed
    case residential
    case office

    var id: String { rawValue }

    var title: String {
        switch self {
        case .mixed: return "综合"
        case .residential: return "住宅小区"
        case .office: return "商业写字楼"
        }
    }
}

struct GeneratedAddressRecord: Identifiable, Hashable, Sendable {
    let id = UUID()
    let region: SelectedChinaRegion
    let streetDetail: String
    let fullAddress: String
    let postalCode: String
    let phoneAreaCode: String
    let recipient: String
    let mobile: String

    var shippingText: String {
        "\(recipient) \(mobile) \(fullAddress)"
    }

    var jsonDictionary: [String: Any] {
        [
            "province": region.province.name,
            "city": region.city.name,
            "district": region.district.name,
            "areaCode": region.district.code,
            "streetDetail": streetDetail,
            "fullAddress": fullAddress,
            "postalCode": postalCode,
            "phoneAreaCode": phoneAreaCode,
            "recipient": recipient,
            "mobile": mobile,
        ]
    }
}

// MARK: - Core Generator & Validator Engine

enum IdentityDataEngine {
    // GB 11643-1999 weights & check digits
    private static let gb11643Weights = [7, 9, 10, 5, 8, 4, 2, 1, 6, 3, 7, 9, 10, 5, 8, 4, 2]
    private static let gb11643Checks: [Character] = ["1", "0", "X", "9", "8", "7", "6", "5", "4", "3", "2"]

    // GB 32100-2015 (Unified Social Credit Code) base-31 alphabet & weights (excludes I, O, Z, S, V)
    private static let usccCharset: [Character] = Array("0123456789ABCDEFGHJKLMNPQRTUWXY")
    private static let usccWeights = [1, 3, 9, 27, 19, 26, 16, 17, 20, 29, 25, 13, 8, 24, 10, 30, 28]

    // Taiwan city letters -> official MOI numeric codes
    private static let taiwanCities: [(letter: Character, code: Int, name: String)] = [
        ("A", 10, "台北市"), ("B", 11, "台中市"), ("C", 12, "基隆市"), ("D", 13, "台南市"),
        ("E", 14, "高雄市"), ("F", 15, "新北市"), ("G", 16, "宜兰县"), ("H", 17, "桃园市"),
        ("I", 34, "嘉义市"), ("J", 18, "新竹县"), ("K", 19, "苗栗县"), ("M", 21, "南投县"),
        ("N", 22, "彰化县"), ("O", 35, "新竹市"), ("P", 23, "云林县"), ("Q", 24, "嘉义县"),
        ("T", 27, "屏东县"), ("U", 28, "花莲县"), ("V", 29, "台东县"), ("W", 32, "金门县"),
        ("X", 30, "澎湖县"), ("Z", 33, "连江县"),
    ]

    // Foreign permanent resident ISO numeric country codes (2023 Five-Star Card)
    private static let foreignNationalities: [(isoNum: String, name: String)] = [
        ("840", "美国 (USA)"), ("826", "英国 (GBR)"), ("392", "日本 (JPN)"),
        ("410", "韩国 (KOR)"), ("702", "新加坡 (SGP)"), ("276", "德国 (DEU)"),
        ("250", "法国 (FRA)"), ("124", "加拿大 (CAN)"), ("036", "澳大利亚 (AUS)"),
        ("458", "马来西亚 (MYS)"),
    ]

    // Malaysia MyKad state birth codes
    private static let malaysiaStates: [(code: String, name: String)] = [
        ("01", "柔佛 (Johor)"), ("02", "吉打 (Kedah)"), ("07", "槟城 (Penang)"),
        ("08", "霹雳 (Perak)"), ("10", "雪兰莪 (Selangor)"), ("12", "沙巴 (Sabah)"),
        ("13", "砂拉越 (Sarawak)"), ("14", "吉隆坡 (Kuala Lumpur)"), ("16", "布城 (Putrajaya)"),
    ]

    // MARK: - Identity Generation

    static func generateIdentities(
        kind: IdentityDocumentKind,
        provinceCode: String?,
        cityCode: String?,
        districtCode: String?,
        gender: IdentityGenderOption,
        minAge: Int = 20,
        maxAge: Int = 52,
        fixedBirthDate: Date? = nil,
        formatted: Bool = true,
        count: Int = 1
    ) -> [GeneratedIdentityRecord] {
        let clampedCount = max(1, min(50, count))
        return (0..<clampedCount).map { _ in
            generateSingleIdentity(
                kind: kind,
                provinceCode: provinceCode,
                cityCode: cityCode,
                districtCode: districtCode,
                gender: gender,
                minAge: minAge,
                maxAge: maxAge,
                fixedBirthDate: fixedBirthDate,
                formatted: formatted
            )
        }
    }

    private static func generateSingleIdentity(
        kind: IdentityDocumentKind,
        provinceCode: String?,
        cityCode: String?,
        districtCode: String?,
        gender: IdentityGenderOption,
        minAge: Int,
        maxAge: Int,
        fixedBirthDate: Date?,
        formatted: Bool
    ) -> GeneratedIdentityRecord {
        let isMale: Bool = {
            switch gender {
            case .male: return true
            case .female: return false
            case .random: return Bool.random()
            }
        }()
        let genderLabel = isMale ? "男" : "女"
        let birth = fixedBirthDate.map(birthComponents(from:)) ?? randomBirthDate(minAge: minAge, maxAge: maxAge)

        switch kind {
        case .chinaMainlandID:
            let region = ChinaRegionDatabase.resolveRegion(
                provinceCode: provinceCode, cityCode: cityCode, districtCode: districtCode, mainlandOnly: true
            )
            let number = buildGB11643ID(prefix6: region.district.code, birth: birth, isMale: isMale)
            return GeneratedIdentityRecord(
                kind: kind, number: number, regionLabel: region.fullPrefix,
                birthDate: birth.dashed, genderLabel: genderLabel, age: birth.age,
                standardLabel: kind.standardLabel, verified: validateGB11643ID(number),
                extraNote: "区划码 \(region.district.code)"
            )

        case .hongKongResidencePermit:
            let number = buildGB11643ID(prefix6: "810000", birth: birth, isMale: isMale)
            return GeneratedIdentityRecord(
                kind: kind, number: number, regionLabel: "香港特别行政区",
                birthDate: birth.dashed, genderLabel: genderLabel, age: birth.age,
                standardLabel: kind.standardLabel, verified: validateGB11643ID(number),
                extraNote: "兼容大陆 18 位实名校验"
            )

        case .macauResidencePermit:
            let number = buildGB11643ID(prefix6: "820000", birth: birth, isMale: isMale)
            return GeneratedIdentityRecord(
                kind: kind, number: number, regionLabel: "澳门特别行政区",
                birthDate: birth.dashed, genderLabel: genderLabel, age: birth.age,
                standardLabel: kind.standardLabel, verified: validateGB11643ID(number),
                extraNote: "兼容大陆 18 位实名校验"
            )

        case .taiwanResidencePermit:
            let number = buildGB11643ID(prefix6: "830000", birth: birth, isMale: isMale)
            return GeneratedIdentityRecord(
                kind: kind, number: number, regionLabel: "台湾省",
                birthDate: birth.dashed, genderLabel: genderLabel, age: birth.age,
                standardLabel: kind.standardLabel, verified: validateGB11643ID(number),
                extraNote: "兼容大陆 18 位实名校验"
            )

        case .hongKongID:
            let number = generateHKID(formatted: formatted)
            return GeneratedIdentityRecord(
                kind: kind, number: number, regionLabel: "中国香港",
                birthDate: nil, genderLabel: nil, age: nil,
                standardLabel: kind.standardLabel, verified: validateHKID(number),
                extraNote: "支持 1～2 位字母前缀"
            )

        case .macauID:
            let number = generateMacauBIR(formatted: formatted)
            return GeneratedIdentityRecord(
                kind: kind, number: number, regionLabel: "中国澳门",
                birthDate: nil, genderLabel: nil, age: nil,
                standardLabel: kind.standardLabel, verified: validateMacauBIR(number),
                extraNote: "首位 1/5/7 合规号段"
            )

        case .taiwanID:
            let (number, cityName) = generateTaiwanID(isMale: isMale)
            return GeneratedIdentityRecord(
                kind: kind, number: number, regionLabel: "中国台湾 · \(cityName)",
                birthDate: nil, genderLabel: genderLabel, age: nil,
                standardLabel: kind.standardLabel, verified: validateTaiwanID(number),
                extraNote: "县市首字母 + 性别码 + MOD-10"
            )

        case .chinaForeignPermanentID:
            let region = ChinaRegionDatabase.resolveRegion(
                provinceCode: provinceCode, cityCode: cityCode, districtCode: districtCode, mainlandOnly: true
            )
            let prov2 = String(region.province.code.prefix(2))
            let nat = foreignNationalities.randomElement()!
            let prefix6 = "9\(prov2)\(nat.isoNum)"
            let number = buildGB11643ID(prefix6: prefix6, birth: birth, isMale: isMale)
            return GeneratedIdentityRecord(
                kind: kind, number: number, regionLabel: "\(nat.name) · 受理地 \(region.province.shortPrefix)",
                birthDate: birth.dashed, genderLabel: genderLabel, age: birth.age,
                standardLabel: kind.standardLabel, verified: validateGB11643ID(number),
                extraNote: "2023 版外国人永居证 (9 开头)"
            )

        case .usSSN:
            let number = generateUSSSN(formatted: formatted)
            return GeneratedIdentityRecord(
                kind: kind, number: number, regionLabel: "美国 (United States)",
                birthDate: nil, genderLabel: nil, age: nil,
                standardLabel: kind.standardLabel, verified: validateUSSSN(number),
                extraNote: "已排除 000 / 666 / 900-999 无效段"
            )

        case .singaporeNRIC:
            let number = generateSingaporeNRIC(birthYear: birth.year)
            return GeneratedIdentityRecord(
                kind: kind, number: number, regionLabel: "新加坡 (Singapore)",
                birthDate: nil, genderLabel: nil, age: nil,
                standardLabel: kind.standardLabel, verified: validateSingaporeNRIC(number),
                extraNote: "按出生年份自动匹配 S/T 前缀"
            )

        case .japanMyNumber:
            let number = generateJapanMyNumber(formatted: formatted)
            return GeneratedIdentityRecord(
                kind: kind, number: number, regionLabel: "日本 (Japan)",
                birthDate: nil, genderLabel: nil, age: nil,
                standardLabel: kind.standardLabel, verified: validateJapanMyNumber(number),
                extraNote: "12 位个人番号 MOD-11 校验"
            )

        case .koreaRRN:
            let number = generateKoreaRRN(birth: birth, isMale: isMale, formatted: formatted)
            return GeneratedIdentityRecord(
                kind: kind, number: number, regionLabel: "韩国 (South Korea)",
                birthDate: birth.dashed, genderLabel: genderLabel, age: birth.age,
                standardLabel: kind.standardLabel, verified: validateKoreaRRN(number),
                extraNote: "含世纪性别码与末位 MOD-11"
            )

        case .ukNINO:
            let number = generateUKNINO(formatted: formatted)
            return GeneratedIdentityRecord(
                kind: kind, number: number, regionLabel: "英国 (United Kingdom)",
                birthDate: nil, genderLabel: nil, age: nil,
                standardLabel: kind.standardLabel, verified: validateUKNINO(number),
                extraNote: "已排除 HMRC 禁用前缀与字母"
            )

        case .germanyTaxID:
            let number = generateGermanyTaxID(formatted: formatted)
            return GeneratedIdentityRecord(
                kind: kind, number: number, regionLabel: "德国 (Germany)",
                birthDate: nil, genderLabel: nil, age: nil,
                standardLabel: kind.standardLabel, verified: validateGermanyTaxID(number),
                extraNote: "11 位 ISO 7064 MOD 11,10"
            )

        case .malaysiaMyKad:
            let (number, stateName) = generateMalaysiaMyKad(birth: birth, isMale: isMale, formatted: formatted)
            return GeneratedIdentityRecord(
                kind: kind, number: number, regionLabel: "马来西亚 · \(stateName)",
                birthDate: birth.dashed, genderLabel: genderLabel, age: birth.age,
                standardLabel: kind.standardLabel, verified: validateMalaysiaMyKad(number),
                extraNote: "出生日期 + 州属码 + 性别奇偶位"
            )
        }
    }

    // MARK: - Specific Official ID Algorithms & Validators

    private struct BirthComponents {
        let year: Int
        let month: Int
        let day: Int
        let age: Int
        var compact: String { String(format: "%04d%02d%02d", year, month, day) }
        var yyMMdd: String { String(format: "%02d%02d%02d", year % 100, month, day) }
        var dashed: String { String(format: "%04d-%02d-%02d", year, month, day) }
    }

    private static func birthComponents(from date: Date) -> BirthComponents {
        let cal = Calendar(identifier: .gregorian)
        let today = Date()
        let nowYear = cal.component(.year, from: today)
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        let year = max(1900, min(nowYear, comps.year ?? 1995))
        let month = max(1, min(12, comps.month ?? 1))
        let day = max(1, min(daysInMonth(year: year, month: month), comps.day ?? 1))
        let normalized = cal.date(from: DateComponents(year: year, month: month, day: day)) ?? date
        let exactAge = cal.dateComponents([.year], from: normalized, to: today).year ?? (nowYear - year)
        return BirthComponents(year: year, month: month, day: day, age: max(0, exactAge))
    }

    private static func randomBirthDate(minAge: Int, maxAge: Int) -> BirthComponents {
        let cal = Calendar(identifier: .gregorian)
        let today = cal.startOfDay(for: Date())
        let lo = max(1, min(minAge, maxAge))
        let hi = max(lo, max(minAge, maxAge))
        if let latest = cal.date(byAdding: .year, value: -lo, to: today),
           let earliestExclusive = cal.date(byAdding: .year, value: -(hi + 1), to: today),
           let earliest = cal.date(byAdding: .day, value: 1, to: earliestExclusive),
           let spanDays = cal.dateComponents([.day], from: earliest, to: latest).day,
           spanDays >= 0,
           let picked = cal.date(byAdding: .day, value: Int.random(in: 0...spanDays), to: earliest) {
            return birthComponents(from: picked)
        }
        let nowYear = cal.component(.year, from: today)
        let age = Int.random(in: lo...hi)
        let year = nowYear - age
        return BirthComponents(year: year, month: 1, day: 1, age: age)
    }

    private static func daysInMonth(year: Int, month: Int) -> Int {
        switch month {
        case 1, 3, 5, 7, 8, 10, 12: return 31
        case 4, 6, 9, 11: return 30
        case 2:
            let leap = (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
            return leap ? 29 : 28
        default: return 28
        }
    }

    private static func isValidDate(year: Int, month: Int, day: Int) -> Bool {
        guard (1900...2099).contains(year), (1...12).contains(month) else { return false }
        return (1...daysInMonth(year: year, month: month)).contains(day)
    }

    /// 18-digit GB 11643-1999 builder (Mainland, HK/MO/TW Residence Permits, 2023 Five-Star Card).
    private static func buildGB11643ID(prefix6: String, birth: BirthComponents, isMale: Bool) -> String {
        let baseSeq = isMale ? (Int.random(in: 0...499) * 2 + 1) : (Int.random(in: 0...498) * 2 + 2)
        let seq = String(format: "%03d", baseSeq)
        let body = prefix6 + birth.compact + seq
        let check = gb11643CheckDigit(for17Digits: body)
        return body + String(check)
    }

    static func gb11643CheckDigit(for17Digits body: String) -> Character {
        let digits = body.compactMap(\.wholeNumberValue)
        guard digits.count == 17 else { return "0" }
        let sum = zip(digits, gb11643Weights).reduce(0) { $0 + $1.0 * $1.1 }
        return gb11643Checks[sum % 11]
    }

    static func validateGB11643ID(_ raw: String) -> Bool {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard s.count == 18 else { return false }
        let chars = Array(s)
        guard chars[0...16].allSatisfy(\.isNumber) else { return false }
        guard let year = Int(String(chars[6...9])),
              let month = Int(String(chars[10...11])),
              let day = Int(String(chars[12...13])),
              isValidDate(year: year, month: month, day: day) else { return false }
        let expected = gb11643CheckDigit(for17Digits: String(chars[0...16]))
        return chars[17] == expected
    }

    /// Hong Kong HKID (Mod-11 official algorithm).
    private static func generateHKID(formatted: Bool) -> String {
        let singlePrefixes: [String] = ["A", "B", "C", "D", "E", "G", "H", "K", "M", "P", "R", "V", "Y", "Z"]
        let doublePrefixes: [String] = ["AB", "BA", "CA", "DA", "EA", "GA", "HA", "KA", "MA", "PA", "XA"]
        let prefix = Int.random(in: 0...4) == 0 ? doublePrefixes.randomElement()! : singlePrefixes.randomElement()!
        let digits = (0..<6).map { _ in Int.random(in: 0...9) }
        let check = hkidCheckDigit(prefix: prefix, digits: digits)
        let num = digits.map(String.init).joined()
        return formatted ? "\(prefix)\(num)(\(check))" : "\(prefix)\(num)\(check)"
    }

    private static func asciiDigits(from raw: String, allowedSeparators: Set<Character> = ["-", " "]) -> [Int]? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var out: [Int] = []
        for ch in trimmed {
            if ch.isASCII, ch.isNumber, let val = ch.wholeNumberValue {
                out.append(val)
            } else if allowedSeparators.contains(ch) {
                continue
            } else {
                return nil
            }
        }
        return out
    }

    static func hkidCheckDigit(prefix: String, digits: [Int]) -> Character {
        let letters = Array(prefix.uppercased())
        let aVal = Int(Character("A").asciiValue!)
        guard !letters.isEmpty, letters.count <= 2,
              let firstASCII = letters[0].asciiValue, firstASCII >= 65, firstASCII <= 90 else {
            return "0"
        }
        let v0: Int
        let v1: Int
        if letters.count == 1 {
            v0 = 36
            v1 = Int(firstASCII) - aVal + 10
        } else {
            guard let secondASCII = letters[1].asciiValue, secondASCII >= 65, secondASCII <= 90 else {
                return "0"
            }
            v0 = Int(firstASCII) - aVal + 10
            v1 = Int(secondASCII) - aVal + 10
        }
        let values = [v0, v1] + digits
        let weights = [9, 8, 7, 6, 5, 4, 3, 2]
        let sum = zip(values, weights).reduce(0) { $0 + $1.0 * $1.1 }
        let rem = sum % 11
        if rem == 0 { return "0" }
        if rem == 1 { return "A" }
        return Character(String(11 - rem))
    }

    static func validateHKID(_ raw: String) -> Bool {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: "(", with: "")
            .replacingOccurrences(of: ")", with: "")
            .replacingOccurrences(of: " ", with: "")
        guard cleaned.count == 8 || cleaned.count == 9 else { return false }
        let chars = Array(cleaned)
        let prefixLen = cleaned.count == 9 ? 2 : 1
        let prefixChars = chars[0..<prefixLen]
        guard prefixChars.allSatisfy({ ch in
            guard let ascii = ch.asciiValue else { return false }
            return ascii >= 65 && ascii <= 90
        }) else { return false }
        let digitChars = chars[prefixLen..<(prefixLen + 6)]
        guard digitChars.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
        let digits = digitChars.compactMap(\.wholeNumberValue)
        let expected = hkidCheckDigit(prefix: String(prefixChars), digits: digits)
        return chars.last == expected
    }

    /// Macau BIR (8 digits, leading 1 / 5 / 7).
    private static func generateMacauBIR(formatted: Bool) -> String {
        let first = ["1", "5", "7"].randomElement()!
        let mid = (0..<6).map { _ in String(Int.random(in: 0...9)) }.joined()
        let last = String(Int.random(in: 0...9))
        return formatted ? "\(first)\(mid)(\(last))" : "\(first)\(mid)\(last)"
    }

    static func validateMacauBIR(_ raw: String) -> Bool {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "(", with: "")
            .replacingOccurrences(of: ")", with: "")
            .replacingOccurrences(of: " ", with: "")
        guard cleaned.count == 8, cleaned.allSatisfy(\.isNumber) else { return false }
        return ["1", "5", "7"].contains(cleaned.first!)
    }

    /// Taiwan National ID (Official MOI Mod-10 algorithm).
    private static func generateTaiwanID(isMale: Bool) -> (String, String) {
        let city = taiwanCities.randomElement()!
        let genderDigit = isMale ? 1 : 2
        let mid = (0..<7).map { _ in Int.random(in: 0...9) }
        let bodyDigits = [genderDigit] + mid
        let check = taiwanCheckDigit(cityCode: city.code, body8Digits: bodyDigits)
        let number = "\(city.letter)\(bodyDigits.map(String.init).joined())\(check)"
        return (number, city.name)
    }

    static func taiwanCheckDigit(cityCode: Int, body8Digits: [Int]) -> Int {
        let n1 = cityCode / 10
        let n2 = cityCode % 10
        let weights = [8, 7, 6, 5, 4, 3, 2, 1]
        let sum = n1 + n2 * 9 + zip(body8Digits, weights).reduce(0) { $0 + $1.0 * $1.1 }
        return (10 - (sum % 10)) % 10
    }

    static func validateTaiwanID(_ raw: String) -> Bool {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard s.count == 10 else { return false }
        let chars = Array(s)
        guard let city = taiwanCities.first(where: { $0.letter == chars[0] }) else { return false }
        guard chars[1] == "1" || chars[1] == "2" || chars[1] == "8" || chars[1] == "9" else { return false }
        guard chars[1...9].allSatisfy(\.isNumber) else { return false }
        let body = chars[1...8].compactMap(\.wholeNumberValue)
        let expected = taiwanCheckDigit(cityCode: city.code, body8Digits: body)
        return chars[9].wholeNumberValue == expected
    }

    /// US SSN (SSA valid range rules: area 001..899 except 666, group 01..99, serial 0001..9999).
    private static func generateUSSSN(formatted: Bool) -> String {
        var area = Int.random(in: 1...899)
        if area == 666 { area = 667 }
        let group = Int.random(in: 1...99)
        let serial = Int.random(in: 1...9999)
        return formatted
            ? String(format: "%03d-%02d-%04d", area, group, serial)
            : String(format: "%03d%02d%04d", area, group, serial)
    }

    static func validateUSSSN(_ raw: String) -> Bool {
        guard let digits = asciiDigits(from: raw), digits.count == 9 else { return false }
        let area = digits[0] * 100 + digits[1] * 10 + digits[2]
        let group = digits[3] * 10 + digits[4]
        let serial = digits[5] * 1000 + digits[6] * 100 + digits[7] * 10 + digits[8]
        return area >= 1 && area <= 899 && area != 666 && group >= 1 && serial >= 1
    }

    /// Singapore NRIC / FIN (Official ICA Mod-11).
    private static func generateSingaporeNRIC(birthYear: Int) -> String {
        let prefix: Character = birthYear >= 2000 ? "T" : "S"
        let yy = birthYear % 100
        let digits = [yy / 10, yy % 10] + (0..<5).map { _ in Int.random(in: 0...9) }
        let check = singaporeCheckLetter(prefix: prefix, digits: digits)
        return "\(prefix)\(digits.map(String.init).joined())\(check)"
    }

    static func singaporeCheckLetter(prefix: Character, digits: [Int]) -> Character {
        let weights = [2, 7, 6, 5, 4, 3, 2]
        let offset: Int
        let table: [Character]
        switch prefix {
        case "S":
            offset = 0
            table = Array("JZIHGFEDCBA")
        case "T":
            offset = 4
            table = Array("JZIHGFEDCBA")
        case "F":
            offset = 0
            table = Array("XWUTRQPNMLK")
        case "G":
            offset = 4
            table = Array("XWUTRQPNMLK")
        default: // M
            offset = 3
            table = Array("KLJNPQRTUWX")
        }
        let sum = offset + zip(digits, weights).reduce(0) { $0 + $1.0 * $1.1 }
        return table[sum % 11]
    }

    static func validateSingaporeNRIC(_ raw: String) -> Bool {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard s.count == 9 else { return false }
        let chars = Array(s)
        guard ["S", "T", "F", "G", "M"].contains(chars[0]) else { return false }
        guard chars[1...7].allSatisfy(\.isNumber) else { return false }
        let digits = chars[1...7].compactMap(\.wholeNumberValue)
        return chars[8] == singaporeCheckLetter(prefix: chars[0], digits: digits)
    }

    /// Japan My Number (12-digit official Mod-11 check digit).
    private static func generateJapanMyNumber(formatted: Bool) -> String {
        let body = [Int.random(in: 1...9)] + (0..<10).map { _ in Int.random(in: 0...9) }
        let check = japanMyNumberCheckDigit(body11: body)
        let all = (body + [check]).map(String.init).joined()
        if !formatted { return all }
        let chars = Array(all)
        return "\(String(chars[0...3]))-\(String(chars[4...7]))-\(String(chars[8...11]))"
    }

    static func japanMyNumberCheckDigit(body11: [Int]) -> Int {
        // n = 1..11 from right to left (index 10 down to 0)
        var sum = 0
        for n in 1...11 {
            let p = body11[11 - n]
            let q = n <= 6 ? (n + 1) : (n - 5)
            sum += p * q
        }
        let rem = sum % 11
        return rem <= 1 ? 0 : (11 - rem)
    }

    static func validateJapanMyNumber(_ raw: String) -> Bool {
        guard let digits = asciiDigits(from: raw), digits.count == 12 else { return false }
        return digits[11] == japanMyNumberCheckDigit(body11: Array(digits[0...10]))
    }

    /// South Korea RRN (13-digit YYMMDD-GNNNNNC with Mod-11 check digit).
    private static func generateKoreaRRN(birth: BirthComponents, isMale: Bool, formatted: Bool) -> String {
        let g: Int = birth.year >= 2000 ? (isMale ? 3 : 4) : (isMale ? 1 : 2)
        let first6 = birth.yyMMdd.compactMap(\.wholeNumberValue)
        let middle5 = [g] + (0..<5).map { _ in Int.random(in: 0...9) }
        let body12 = first6 + middle5
        let check = koreaRRNCheckDigit(body12: body12)
        let left = first6.map(String.init).joined()
        let right = (middle5 + [check]).map(String.init).joined()
        return formatted ? "\(left)-\(right)" : "\(left)\(right)"
    }

    static func koreaRRNCheckDigit(body12: [Int]) -> Int {
        let weights = [2, 3, 4, 5, 6, 7, 8, 9, 2, 3, 4, 5]
        let sum = zip(body12, weights).reduce(0) { $0 + $1.0 * $1.1 }
        return (11 - (sum % 11)) % 10
    }

    static func validateKoreaRRN(_ raw: String) -> Bool {
        guard let digits = asciiDigits(from: raw), digits.count == 13 else { return false }
        let g = digits[6]
        guard (1...8).contains(g) else { return false }
        let yy = digits[0] * 10 + digits[1]
        let mm = digits[2] * 10 + digits[3]
        let dd = digits[4] * 10 + digits[5]
        let century = (g == 3 || g == 4 || g == 7 || g == 8) ? 2000 : 1900
        guard isValidDate(year: century + yy, month: mm, day: dd) else { return false }
        return digits[12] == koreaRRNCheckDigit(body12: Array(digits[0...11]))
    }

    /// UK National Insurance Number (HMRC valid prefix & suffix rules).
    private static func generateUKNINO(formatted: Bool) -> String {
        let firstPool = Array("ABCEGHJKLMNOPRSTWXYZ")
        let secondPool = Array("ABCEGHJKLMNPRSTWXYZ")
        let forbidden: Set<String> = ["BG", "GB", "NK", "KN", "TN", "NT", "ZZ"]
        var prefix = "AB"
        for _ in 0..<20 {
            let candidate = "\(firstPool.randomElement()!)\(secondPool.randomElement()!)"
            if !forbidden.contains(candidate) {
                prefix = candidate
                break
            }
        }
        let d1 = String(format: "%02d", Int.random(in: 0...99))
        let d2 = String(format: "%02d", Int.random(in: 0...99))
        let d3 = String(format: "%02d", Int.random(in: 0...99))
        let suffix = ["A", "B", "C", "D"].randomElement()!
        return formatted ? "\(prefix) \(d1) \(d2) \(d3) \(suffix)" : "\(prefix)\(d1)\(d2)\(d3)\(suffix)"
    }

    static func validateUKNINO(_ raw: String) -> Bool {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().replacingOccurrences(of: " ", with: "")
        guard cleaned.count == 9 else { return false }
        let chars = Array(cleaned)
        let firstOK = Set("ABCEGHJKLMNOPRSTWXYZ")
        let secondOK = Set("ABCEGHJKLMNPRSTWXYZ")
        let forbidden: Set<String> = ["BG", "GB", "NK", "KN", "TN", "NT", "ZZ"]
        let prefix = String(chars[0...1])
        guard firstOK.contains(chars[0]), secondOK.contains(chars[1]), !forbidden.contains(prefix) else { return false }
        guard chars[2...7].allSatisfy(\.isNumber) else { return false }
        return ["A", "B", "C", "D"].contains(chars[8])
    }

    /// Germany Steuer-ID (11 digits, official frequency constraint + ISO 7064 MOD 11,10).
    private static func generateGermanyTaxID(formatted: Bool) -> String {
        // Pick 9 distinct digits from 0..9, duplicate one of them to form 10 digits, ensure first != 0.
        var distinct = Array(0...9).shuffled()
        _ = distinct.popLast() // 9 distinct digits (1 unused)
        let repeated = distinct.randomElement()!
        var body10 = distinct + [repeated]
        body10.shuffle()
        if body10[0] == 0 {
            if let nonZero = body10.firstIndex(where: { $0 != 0 }) {
                body10.swapAt(0, nonZero)
            }
        }
        let check = iso7064Mod1110CheckDigit(body10)
        let all = (body10 + [check]).map(String.init).joined()
        if !formatted { return all }
        let chars = Array(all)
        return "\(String(chars[0...1])) \(String(chars[2...4])) \(String(chars[5...7])) \(String(chars[8...10]))"
    }

    static func iso7064Mod1110CheckDigit(_ digits: [Int]) -> Int {
        var product = 10
        for d in digits {
            var sum = (d + product) % 10
            if sum == 0 { sum = 10 }
            product = (2 * sum) % 11
        }
        let check = 11 - product
        return check == 10 ? 0 : check
    }

    static func validateGermanyTaxID(_ raw: String) -> Bool {
        guard let digits = asciiDigits(from: raw), digits.count == 11, digits[0] != 0 else { return false }
        let body = Array(digits[0...9])
        var counts: [Int: Int] = [:]
        for d in body { counts[d, default: 0] += 1 }
        let freqValues = counts.values.sorted()
        let validFreq = (freqValues == [1, 1, 1, 1, 1, 1, 1, 1, 2]) || (freqValues == [1, 1, 1, 1, 1, 1, 1, 3])
        guard validFreq else { return false }
        return digits[10] == iso7064Mod1110CheckDigit(body)
    }

    /// Malaysia MyKad (12 digits: YYMMDD-PB-###G).
    private static func generateMalaysiaMyKad(birth: BirthComponents, isMale: Bool, formatted: Bool) -> (String, String) {
        let state = malaysiaStates.randomElement()!
        let serial3 = String(format: "%03d", Int.random(in: 1...999))
        let lastDigit = Int.random(in: 0...4) * 2 + (isMale ? 1 : 0)
        let number = formatted
            ? "\(birth.yyMMdd)-\(state.code)-\(serial3)\(lastDigit)"
            : "\(birth.yyMMdd)\(state.code)\(serial3)\(lastDigit)"
        return (number, state.name)
    }

    static func validateMalaysiaMyKad(_ raw: String) -> Bool {
        guard let digits = asciiDigits(from: raw), digits.count == 12 else { return false }
        let yy = digits[0] * 10 + digits[1]
        let mm = digits[2] * 10 + digits[3]
        let dd = digits[4] * 10 + digits[5]
        let year = yy <= 26 ? (2000 + yy) : (1900 + yy)
        return isValidDate(year: year, month: mm, day: dd)
    }

    // MARK: - Unified Smart Validator (Auto-detect & Verify)

    static func validateAny(_ rawInput: String) -> IdentityValidationReport {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return IdentityValidationReport(isValid: false, detectedKind: nil, summary: "请输入证件号或统一社会信用代码", details: [])
        }
        let upper = trimmed.uppercased()

        // 1. 18-digit GB 11643-1999 (Mainland / HK-MO-TW Residence / Five-Star Card)
        if upper.count == 18 && upper.prefix(17).allSatisfy({ $0.isASCII && $0.isNumber }) {
            let valid = validateGB11643ID(upper)
            // Real GB 32100-2015 company USCCs often start with "91" and have all-numeric
            // positions 1..17. If GB 11643 validation fails and USCC passes, fall through to Branch 2.
            let isLikelyValidUSCC = !valid && ["1", "5", "9", "Y"].contains(upper.first!) && validateUSCC(upper)
            if !isLikelyValidUSCC {
                let prefix6 = String(upper.prefix(6))
                let kind: IdentityDocumentKind
                let region: String
                if prefix6.hasPrefix("9") {
                    kind = .chinaForeignPermanentID
                    region = "外国人永久居留身份证"
                } else if prefix6 == "810000" {
                    kind = .hongKongResidencePermit
                    region = "香港特别行政区"
                } else if prefix6 == "820000" {
                    kind = .macauResidencePermit
                    region = "澳门特别行政区"
                } else if prefix6 == "830000" {
                    kind = .taiwanResidencePermit
                    region = "台湾省"
                } else {
                    kind = .chinaMainlandID
                    region = ChinaRegionDatabase.lookupAreaName(forSixDigitCode: prefix6) ?? "区划码 \(prefix6)"
                }
                let chars = Array(upper)
                let birth = "\(String(chars[6...9]))-\(String(chars[10...11]))-\(String(chars[12...13]))"
                let gender = ((chars[16].wholeNumberValue ?? 0) % 2 == 1) ? "男" : "女"
                return IdentityValidationReport(
                    isValid: valid,
                    detectedKind: kind,
                    summary: valid ? "校验通过 · \(kind.title)" : "校验位或日期无效（\(kind.title)）",
                    details: valid ? ["归属地：\(region)", "出生日期：\(birth)", "性别：\(gender)"] : ["期望校验位：\(gb11643CheckDigit(for17Digits: String(chars[0...16])))"]
                )
            }
        }

        // 2. 18-char GB 32100-2015 Unified Social Credit Code
        if upper.count == 18 && ["1", "5", "9", "Y"].contains(upper.first!) {
            let valid = validateUSCC(upper)
            let area6 = String(Array(upper)[2...7])
            let area = ChinaRegionDatabase.lookupAreaName(forSixDigitCode: area6) ?? "区划码 \(area6)"
            return IdentityValidationReport(
                isValid: valid,
                detectedKind: nil,
                summary: valid ? "校验通过 · 统一社会信用代码 (GB 32100-2015)" : "统一社会信用代码校验失败",
                details: valid ? ["登记机关区划：\(area)", "校验算法：MOD-31"] : ["请检查 18 位字符与末位校验码"]
            )
        }

        // 3. Taiwan ID (10 chars, letter + 9 digits)
        if upper.count == 10 && upper.first?.isLetter == true && upper.dropFirst().allSatisfy({ $0.isASCII && $0.isNumber }) {
            let valid = validateTaiwanID(upper)
            let city = taiwanCities.first(where: { $0.letter == upper.first })?.name ?? "未知"
            let genderCode = Array(upper)[1]
            let gender = (genderCode == "1" || genderCode == "8") ? "男" : "女"
            return IdentityValidationReport(
                isValid: valid, detectedKind: .taiwanID,
                summary: valid ? "校验通过 · 台湾国民身份证 (MOD-10)" : "台湾身份证校验位无效",
                details: valid ? ["发证县市：\(city)", "性别：\(gender)"] : []
            )
        }

        // 4. HKID
        if validateHKID(upper) {
            return IdentityValidationReport(
                isValid: true, detectedKind: .hongKongID,
                summary: "校验通过 · 香港居民身份证 (HKID MOD-11)",
                details: ["算法：香港入境处 MOD-11 校验"]
            )
        }

        // 5. Singapore NRIC / FIN
        if validateSingaporeNRIC(upper) {
            return IdentityValidationReport(
                isValid: true, detectedKind: .singaporeNRIC,
                summary: "校验通过 · 新加坡 NRIC / FIN (MOD-11)",
                details: ["前缀：\(upper.prefix(1))"]
            )
        }

        // 6. UK NINO
        if validateUKNINO(upper) {
            return IdentityValidationReport(
                isValid: true, detectedKind: .ukNINO,
                summary: "校验通过 · 英国国民保险号 (UK NINO)",
                details: ["符合 HMRC 有效前缀与后缀规则"]
            )
        }

        // 7. South Korea RRN (13 digits)
        if upper.filter(\.isNumber).count == 13 && validateKoreaRRN(upper) {
            return IdentityValidationReport(
                isValid: true, detectedKind: .koreaRRN,
                summary: "校验通过 · 韩国居民登录号 (RRN MOD-11)",
                details: []
            )
        }

        // 8. Malaysia MyKad (6-2-4 formatted) or Japan My Number (12 digits)
        if let digits12 = asciiDigits(from: upper), digits12.count == 12 {
            let parts = upper.split(separator: "-")
            let looksLikeMyKad = parts.count == 3 && parts[0].count == 6 && parts[1].count == 2 && parts[2].count == 4
            if looksLikeMyKad && validateMalaysiaMyKad(upper) {
                return IdentityValidationReport(
                    isValid: true, detectedKind: .malaysiaMyKad,
                    summary: "校验通过 · 马来西亚 MyKad",
                    details: []
                )
            }
            if validateJapanMyNumber(upper) {
                return IdentityValidationReport(
                    isValid: true, detectedKind: .japanMyNumber,
                    summary: "校验通过 · 日本个人番号 (My Number MOD-11)",
                    details: []
                )
            }
            if validateMalaysiaMyKad(upper) {
                return IdentityValidationReport(
                    isValid: true, detectedKind: .malaysiaMyKad,
                    summary: "校验通过 · 马来西亚 MyKad",
                    details: []
                )
            }
        }

        // 9. Germany Tax ID (11 digits)
        if upper.filter(\.isNumber).count == 11 && validateGermanyTaxID(upper) {
            return IdentityValidationReport(
                isValid: true, detectedKind: .germanyTaxID,
                summary: "校验通过 · 德国身份税号 (ISO 7064 MOD 11,10)",
                details: []
            )
        }

        // 10. US SSN (9 digits)
        if upper.filter(\.isNumber).count == 9 && validateUSSSN(upper) {
            return IdentityValidationReport(
                isValid: true, detectedKind: .usSSN,
                summary: "校验通过 · 美国社会安全号 (US SSN)",
                details: ["符合 SSA 有效号段规则"]
            )
        }

        // 11. Macau BIR (8 digits)
        if validateMacauBIR(upper) {
            return IdentityValidationReport(
                isValid: true, detectedKind: .macauID,
                summary: "校验通过 · 澳门居民身份证 (BIR)",
                details: ["符合 8 位 1/5/7 首位规则"]
            )
        }

        return IdentityValidationReport(
            isValid: false, detectedKind: nil,
            summary: "未通过已知证件或信用代码校验",
            details: ["支持大陆/港澳台/海外证件及 18 位统一社会信用代码"]
        )
    }

    // MARK: - Unified Social Credit Code (GB 32100-2015 Mod-31)

    static func generateUSCC(areaCode6: String) -> String {
        let cleanArea = areaCode6.count == 6 && areaCode6.allSatisfy(\.isNumber) ? areaCode6 : "110105"
        // Position 1: 9 (Market regulation), Position 2: 1 (Enterprise)
        var body = Array("91" + cleanArea)
        // Positions 9..17: 9-char organization code from base-31 charset
        for _ in 0..<9 {
            body.append(usccCharset.randomElement()!)
        }
        let check = usccCheckCharacter(for17Chars: body)
        return String(body) + String(check)
    }

    static func usccCheckCharacter(for17Chars chars: [Character]) -> Character {
        guard chars.count == 17 else { return "0" }
        var sum = 0
        for (idx, ch) in chars.enumerated() {
            guard let val = usccCharset.firstIndex(of: ch) else { return "0" }
            sum += val * usccWeights[idx]
        }
        let checkIndex = (31 - (sum % 31)) % 31
        return usccCharset[checkIndex]
    }

    static func validateUSCC(_ raw: String) -> Bool {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard s.count == 18 else { return false }
        let chars = Array(s)
        guard chars.allSatisfy({ usccCharset.contains($0) }) else { return false }
        guard chars[2...7].allSatisfy(\.isNumber) else { return false }
        return chars[17] == usccCheckCharacter(for17Chars: Array(chars[0...16]))
    }

    // MARK: - Company Generation

    private static let brandRoots = [
        "星河", "云帆", "智汇", "启明", "蓝鲸", "清风", "远景", "微光", "极客", "天枢",
        "凌云", "海纳", "辰光", "明德", "华创", "瑞景", "博远", "新途", "数科", "鸿途",
        "景行", "致远", "恒信", "森海", "极光", "青禾", "百川", "云起", "知行", "卓创",
    ]

    private static let surnamePool = [
        "陈", "林", "张", "李", "王", "刘", "黄", "周", "吴", "徐",
        "孙", "马", "朱", "胡", "郭", "何", "高", "罗", "郑", "梁",
    ]

    private static let givenNamePool = [
        "明轩", "嘉禾", "思源", "子涵", "宇航", "清晏", "文博", "知行", "浩然", "雨桐",
        "景澄", "若溪", "书瑶", "逸飞", "晨曦", "泽楷", "欣怡", "峻熙", "雅宁", "致远",
    ]

    static func generateCompanies(
        provinceCode: String?,
        cityCode: String?,
        districtCode: String?,
        industry: CompanyIndustry,
        count: Int = 1
    ) -> [GeneratedCompanyRecord] {
        let clampedCount = max(1, min(50, count))
        return (0..<clampedCount).map { _ in
            let region = ChinaRegionDatabase.resolveRegion(
                provinceCode: provinceCode, cityCode: cityCode, districtCode: districtCode, mainlandOnly: false
            )
            let brand = brandRoots.randomElement()!
            let suffix = industry.suffixes.randomElement()!
            let name = "\(region.companyCityPrefix)\(brand)\(suffix)"
            let uscc = generateUSCC(areaCode6: region.district.code)
            let address = generateAddressLine(region: region, scene: .office)
            let legalRep = "\(surnamePool.randomElement()!)\(givenNamePool.randomElement()!)"
            let capitals = ["100 万元人民币", "200 万元人民币", "500 万元人民币", "1,000 万元人民币", "2,000 万元人民币", "5,000 万元人民币"]
            let year = Int.random(in: 2015...2025)
            let month = Int.random(in: 1...12)
            let day = Int.random(in: 1...daysInMonth(year: year, month: month))
            let phone = "\(region.city.areaCode)-\(Int.random(in: 2000...8999))\(String(format: "%04d", Int.random(in: 0...9999)))"
            let bankAccount = generateLuhnBankAccount()

            return GeneratedCompanyRecord(
                name: name,
                uscc: uscc,
                usccVerified: validateUSCC(uscc),
                region: region,
                registeredAddress: "\(region.fullPrefix)\(address)",
                legalRepresentative: legalRep,
                registeredCapital: capitals.randomElement()!,
                establishedDate: String(format: "%04d-%02d-%02d", year, month, day),
                industry: industry.title,
                phone: phone,
                bankAccount: bankAccount
            )
        }
    }

    private static func generateLuhnBankAccount() -> String {
        let prefixes = ["622202", "622848", "621700", "622588", "621483"]
        var digits = prefixes.randomElement()!.compactMap(\.wholeNumberValue)
        for _ in 0..<12 { digits.append(Int.random(in: 0...9)) }
        var sum = 0
        for (idx, d) in digits.reversed().enumerated() {
            if idx % 2 == 0 {
                let doubled = d * 2
                sum += doubled > 9 ? doubled - 9 : doubled
            } else {
                sum += d
            }
        }
        let check = (10 - (sum % 10)) % 10
        digits.append(check)
        return digits.map(String.init).joined()
    }

    // MARK: - Address Generation

    private static let roadNames = [
        "科技南路", "人民中路", "中山大道", "高新大道", "建设北路", "青年路", "创业路",
        "滨江大道", "文三西路", "解放东路", "学院路", "和平路", "兴业路", "华强北路",
        "锦绣路", "朝阳北路", "世纪大道", "望京街", "深南大道", "天府大道",
    ]

    private static let residentialCompounds = [
        "翠湖花园", "锦绣家园", "碧水湾小区", "梧桐苑", "星河湾", "万科城市花园",
        "绿地中央广场", "金地名津", "朗诗国际街区", "云顶雅苑", "枫林雅居", "悦府",
    ]

    private static let officeBuildings = [
        "高新科技大厦", "国际金融中心", "软件产业基地", "创智云谷大厦", "环球贸易中心",
        "互联网产业园", "数字经济大厦", "智慧创新中心", "总部经济广场", "时代广场",
    ]

    static func generateAddresses(
        provinceCode: String?,
        cityCode: String?,
        districtCode: String?,
        scene: AddressScene = .mixed,
        count: Int = 1
    ) -> [GeneratedAddressRecord] {
        let clampedCount = max(1, min(50, count))
        return (0..<clampedCount).map { _ in
            let region = ChinaRegionDatabase.resolveRegion(
                provinceCode: provinceCode, cityCode: cityCode, districtCode: districtCode, mainlandOnly: false
            )
            let street = generateAddressLine(region: region, scene: scene)
            let recipient = "\(surnamePool.randomElement()!)\(givenNamePool.randomElement()!)"
            let mobilePrefix = ["138", "139", "150", "158", "186", "188", "177", "199"].randomElement()!
            let mobile = mobilePrefix + String(format: "%08d", Int.random(in: 1000_0000...9999_9999))
            return GeneratedAddressRecord(
                region: region,
                streetDetail: street,
                fullAddress: "\(region.fullPrefix)\(street)",
                postalCode: region.district.postalCode,
                phoneAreaCode: region.city.areaCode,
                recipient: recipient,
                mobile: mobile
            )
        }
    }

    private static func generateAddressLine(region: SelectedChinaRegion, scene: AddressScene) -> String {
        let road = roadNames.randomElement()!
        let number = Int.random(in: 8...688)
        let isOffice: Bool = {
            switch scene {
            case .office: return true
            case .residential: return false
            case .mixed: return Bool.random()
            }
        }()
        if isOffice {
            let building = officeBuildings.randomElement()!
            let block = ["A座", "B座", "C座", "1号楼", "2号楼"].randomElement()!
            let floor = Int.random(in: 3...28)
            let room = String(format: "%02d%02d", floor, Int.random(in: 1...18))
            return "\(road)\(number)号\(building)\(block)\(floor)层\(room)室"
        } else {
            let compound = residentialCompounds.randomElement()!
            let building = Int.random(in: 1...24)
            let unit = Int.random(in: 1...4)
            let floor = Int.random(in: 2...26)
            let room = String(format: "%02d0%d", floor, Int.random(in: 1...4))
            return "\(road)\(number)号\(compound)\(building)栋\(unit)单元\(room)室"
        }
    }

    static func encodeJSON(_ objects: [[String: Any]]) -> String {
        let payload: Any = objects.count == 1 ? objects[0] : objects
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
              let string = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return string
    }
}
