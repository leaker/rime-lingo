// Syllable -> keys for the double pinyin layouts of rime-ice 2026.06.30 (registry.json). Not written
// by hand: every syllable of its cn_dicts (plus "lue" and "nue") was run through the speller/algebra
// of each double_pinyin*.schema.yaml.
enum DoublePinyinTable {
    static let columns = ["flypy", "ziranma", "mspy", "sogou", "abc", "ziguang", "jiajia"]

    /// The usual spelling: the one reached by xform/xlit alone, or the two-key spelling a derive
    /// rule adds where that one is not two keys. Each entry: syllable flypy ziranma mspy sogou abc ziguang jiajia
    static let rows = """
    a aa aa aa aa oa oa aa, ai ai ai al al ol op as, an an an aj aj oj or af, ang ah ah ah ah oh os ag,
    ao ao ao ak ak ok oq ad, ba ba ba ba ba ba ba ba, bai bd bl bl bl bl bp bs, ban bj bj bj bj bj br bf,
    bang bh bh bh bh bh bs bg, bao bc bk bk bk bk bq bd, bei bw bz bz bz bq bk bw, ben bf bf bf bf bf bw br,
    beng bg bg bg bg bg bt bt, bi bi bi bi bi bi bi bi, bian bm bm bm bm bw bf bj, biang bl bd bd bd bt bg bh,
    biao bn bc bc bc bz bb bk, bie bp bx bx bx bx bd bm, bin bb bn bn bn bc by bl, bing bk by b; b; by b; bq,
    bo bo bo bo bo bo bo bo, bu bu bu bu bu bu bu bu, ca ca ca ca ca ca ca ca, cai cd cl cl cl cl cp cs,
    can cj cj cj cj cj cr cf, cang ch ch ch ch ch cs cg, cao cc ck ck ck ck cq cd, ce ce ce ce ce ce ce ce,
    cei cw cz cz cz cq ck cw, cen cf cf cf cf cf cw cr, ceng cg cg cg cg cg ct ct, cha ia ia ia ia ea aa ua,
    chai id il il il el ap us, chan ij ij ij ij ej ar uf, chang ih ih ih ih eh as ug, chao ic ik ik ik ek aq ud,
    che ie ie ie ie ee ae ue, chen if if if if ef aw ur, cheng ig ig ig ig eg at ut, chi ii ii ii ii ei ai ui,
    chong is is is is es ah uy, chou iz ib ib ib eb az up, chu iu iu iu iu eu au uu, chua ix iw iw iw ed ax ub,
    chuai ik iy iy iy ec ay ux, chuan ir ir ir ir ep al uc, chuang il id id id et ag uh, chui iv iv iv iv em an uv,
    chun iy ip ip ip en am uz, chuo io io io io eo ao uo, ci ci ci ci ci ci ci ci, cong cs cs cs cs cs ch cy,
    cou cz cb cb cb cb cz cp, cu cu cu cu cu cu cu cu, cuan cr cr cr cr cp cl cc, cui cv cv cv cv cm cn cv,
    cun cy cp cp cp cn cm cz, cuo co co co co co co co, da da da da da da da da, dai dd dl dl dl dl dp ds,
    dan dj dj dj dj dj dr df, dang dh dh dh dh dh ds dg, dao dc dk dk dk dk dq dd, de de de de de de de de,
    dei dw dz dz dz dq dk dw, den df df df df df dw dr, deng dg dg dg dg dg dt dt, di di di di di di di di,
    dia dx dw dw dw dd dx db, dian dm dm dm dm dw df dj, diao dn dc dc dc dz db dk, die dp dx dx dx dx dd dm,
    ding dk dy d; d; dy d; dq, diu dq dq dq dq dr dj dn, dong ds ds ds ds ds dh dy, dou dz db db db db dz dp,
    du du du du du du du du, duan dr dr dr dr dp dl dc, dui dv dv dv dv dm dn dv, dun dy dp dp dp dn dm dz,
    duo do do do do do do do, e ee ee ee ee oe oe ee, ei ei ei ez ez oq ok ew, en en en ef ef of ow er,
    eng eg eg eg eg og ot et, er er er er er or oj eq, fa fa fa fa fa fa fa fa, fan fj fj fj fj fj fr ff,
    fang fh fh fh fh fh fs fg, fei fw fz fz fz fq fk fw, fen ff ff ff ff ff fw fr, feng fg fg fg fg fg ft ft,
    fiao fn fc fc fc fz fb fk, fo fo fo fo fo fo fo fo, fou fz fb fb fb fb fz fp, fu fu fu fu fu fu fu fu,
    ga ga ga ga ga ga ga ga, gai gd gl gl gl gl gp gs, gan gj gj gj gj gj gr gf, gang gh gh gh gh gh gs gg,
    gao gc gk gk gk gk gq gd, ge ge ge ge ge ge ge ge, gei gw gz gz gz gq gk gw, gen gf gf gf gf gf gw gr,
    geng gg gg gg gg gg gt gt, gong gs gs gs gs gs gh gy, gou gz gb gb gb gb gz gp, gu gu gu gu gu gu gu gu,
    gua gx gw gw gw gd gx gb, guai gk gy gy gy gc gy gx, guan gr gr gr gr gp gl gc, guang gl gd gd gd gt gg gh,
    gui gv gv gv gv gm gn gv, gun gy gp gp gp gn gm gz, guo go go go go go go go, ha ha ha ha ha ha ha ha,
    hai hd hl hl hl hl hp hs, han hj hj hj hj hj hr hf, hang hh hh hh hh hh hs hg, hao hc hk hk hk hk hq hd,
    he he he he he he he he, hei hw hz hz hz hq hk hw, hen hf hf hf hf hf hw hr, heng hg hg hg hg hg ht ht,
    hong hs hs hs hs hs hh hy, hou hz hb hb hb hb hz hp, hu hu hu hu hu hu hu hu, hua hx hw hw hw hd hx hb,
    huai hk hy hy hy hc hy hx, huan hr hr hr hr hp hl hc, huang hl hd hd hd ht hg hh, hui hv hv hv hv hm hn hv,
    hun hy hp hp hp hn hm hz, huo ho ho ho ho ho ho ho, ji ji ji ji ji ji ji ji, jia jx jw jw jw jd jx jb,
    jian jm jm jm jm jw jf jj, jiang jl jd jd jd jt jg jh, jiao jn jc jc jc jz jb jk, jie jp jx jx jx jx jd jm,
    jin jb jn jn jn jc jy jl, jing jk jy j; j; jy j; jq, jiong js js js js js jh jy, jiu jq jq jq jq jr jj jn,
    ju ju ju ju ju ju ju ju, juan jr jr jr jr jp jl jc, jue jt jt jt jt jm jn jx, jun jy jp jp jp jn jm jz,
    ka ka ka ka ka ka ka ka, kai kd kl kl kl kl kp ks, kan kj kj kj kj kj kr kf, kang kh kh kh kh kh ks kg,
    kao kc kk kk kk kk kq kd, ke ke ke ke ke ke ke ke, kei kw kz kz kz kq kk kw, ken kf kf kf kf kf kw kr,
    keng kg kg kg kg kg kt kt, kong ks ks ks ks ks kh ky, kou kz kb kb kb kb kz kp, ku ku ku ku ku ku ku ku,
    kua kx kw kw kw kd kx kb, kuai kk ky ky ky kc ky kx, kuan kr kr kr kr kp kl kc, kuang kl kd kd kd kt kg kh,
    kui kv kv kv kv km kn kv, kun ky kp kp kp kn km kz, kuo ko ko ko ko ko ko ko, la la la la la la la la,
    lai ld ll ll ll ll lp ls, lan lj lj lj lj lj lr lf, lang lh lh lh lh lh ls lg, lao lc lk lk lk lk lq ld,
    le le le le le le le le, lei lw lz lz lz lq lk lw, leng lg lg lg lg lg lt lt, li li li li li li li li,
    lia lx lw lw lw ld lx lb, lian lm lm lm lm lw lf lj, liang ll ld ld ld lt lg lh, liao ln lc lc lc lz lb lk,
    lie lp lx lx lx lx ld lm, lin lb ln ln ln lc ly ll, ling lk ly l; l; ly l; lq, liu lq lq lq lq lr lj ln,
    lo lo lo lo lo lo lo lo, long ls ls ls ls ls lh ly, lou lz lb lb lb lb lz lp, lu lu lu lu lu lu lu lu,
    luan lr lr lr lr lp ll lc, lue lt lt lt lt lm ln lx, lun ly lp lp lp ln lm lz, luo lo lo lo lo lo lo lo,
    lv lv lv ly ly lv lv lv, lve lt lt lt lt lm ln lx, ma ma ma ma ma ma ma ma, mai md ml ml ml ml mp ms,
    man mj mj mj mj mj mr mf, mang mh mh mh mh mh ms mg, mao mc mk mk mk mk mq md, me me me me me me me me,
    mei mw mz mz mz mq mk mw, men mf mf mf mf mf mw mr, meng mg mg mg mg mg mt mt, mi mi mi mi mi mi mi mi,
    mian mm mm mm mm mw mf mj, miao mn mc mc mc mz mb mk, mie mp mx mx mx mx md mm, min mb mn mn mn mc my ml,
    ming mk my m; m; my m; mq, miu mq mq mq mq mr mj mn, mo mo mo mo mo mo mo mo, mou mz mb mb mb mb mz mp,
    mu mu mu mu mu mu mu mu, na na na na na na na na, nai nd nl nl nl nl np ns, nan nj nj nj nj nj nr nf,
    nang nh nh nh nh nh ns ng, nao nc nk nk nk nk nq nd, ne ne ne ne ne ne ne ne, nei nw nz nz nz nq nk nw,
    nen nf nf nf nf nf nw nr, neng ng ng ng ng ng nt nt, ni ni ni ni ni ni ni ni, nia nx nw nw nw nd nx nb,
    nian nm nm nm nm nw nf nj, niang nl nd nd nd nt ng nh, niao nn nc nc nc nz nb nk, nie np nx nx nx nx nd nm,
    nin nb nn nn nn nc ny nl, ning nk ny n; n; ny n; nq, niu nq nq nq nq nr nj nn, nong ns ns ns ns ns nh ny,
    nou nz nb nb nb nb nz np, nu nu nu nu nu nu nu nu, nuan nr nr nr nr np nl nc, nue nt nt nt nt nm nn nx,
    nun ny np np np nn nm nz, nuo no no no no no no no, nv nv nv ny ny nv nv nv, nve nt nt nt nt nm nn nx,
    o oo oo oo oo oo oo oo, ou ou ou ou ou ob oz ou, pa pa pa pa pa pa pa pa, pai pd pl pl pl pl pp ps,
    pan pj pj pj pj pj pr pf, pang ph ph ph ph ph ps pg, pao pc pk pk pk pk pq pd, pei pw pz pz pz pq pk pw,
    pen pf pf pf pf pf pw pr, peng pg pg pg pg pg pt pt, pi pi pi pi pi pi pi pi, pian pm pm pm pm pw pf pj,
    piao pn pc pc pc pz pb pk, pie pp px px px px pd pm, pin pb pn pn pn pc py pl, ping pk py p; p; py p; pq,
    po po po po po po po po, pou pz pb pb pb pb pz pp, pu pu pu pu pu pu pu pu, qi qi qi qi qi qi qi qi,
    qia qx qw qw qw qd qx qb, qian qm qm qm qm qw qf qj, qiang ql qd qd qd qt qg qh, qiao qn qc qc qc qz qb qk,
    qie qp qx qx qx qx qd qm, qin qb qn qn qn qc qy ql, qing qk qy q; q; qy q; qq, qiong qs qs qs qs qs qh qy,
    qiu qq qq qq qq qr qj qn, qu qu qu qu qu qu qu qu, quan qr qr qr qr qp ql qc, que qt qt qt qt qm qn qx,
    qun qy qp qp qp qn qm qz, ran rj rj rj rj rj rr rf, rang rh rh rh rh rh rs rg, rao rc rk rk rk rk rq rd,
    re re re re re re re re, ren rf rf rf rf rf rw rr, reng rg rg rg rg rg rt rt, ri ri ri ri ri ri ri ri,
    rong rs rs rs rs rs rh ry, rou rz rb rb rb rb rz rp, ru ru ru ru ru ru ru ru, rua rx rw rw rw rd rx rb,
    ruan rr rr rr rr rp rl rc, rui rv rv rv rv rm rn rv, run ry rp rp rp rn rm rz, ruo ro ro ro ro ro ro ro,
    sa sa sa sa sa sa sa sa, sai sd sl sl sl sl sp ss, san sj sj sj sj sj sr sf, sang sh sh sh sh sh ss sg,
    sao sc sk sk sk sk sq sd, se se se se se se se se, sen sf sf sf sf sf sw sr, seng sg sg sg sg sg st st,
    sha ua ua ua ua va ia ia, shai ud ul ul ul vl ip is, shan uj uj uj uj vj ir if, shang uh uh uh uh vh is ig,
    shao uc uk uk uk vk iq id, she ue ue ue ue ve ie ie, shei uw uz uz uz vq ik iw, shen uf uf uf uf vf iw ir,
    sheng ug ug ug ug vg it it, shi ui ui ui ui vi ii ii, shou uz ub ub ub vb iz ip, shu uu uu uu uu vu iu iu,
    shua ux uw uw uw vd ix ib, shuai uk uy uy uy vc iy ix, shuan ur ur ur ur vp il ic, shuang ul ud ud ud vt ig ih,
    shui uv uv uv uv vm in iv, shun uy up up up vn im iz, shuo uo uo uo uo vo io io, si si si si si si si si,
    song ss ss ss ss ss sh sy, sou sz sb sb sb sb sz sp, su su su su su su su su, suan sr sr sr sr sp sl sc,
    sui sv sv sv sv sm sn sv, sun sy sp sp sp sn sm sz, suo so so so so so so so, ta ta ta ta ta ta ta ta,
    tai td tl tl tl tl tp ts, tan tj tj tj tj tj tr tf, tang th th th th th ts tg, tao tc tk tk tk tk tq td,
    te te te te te te te te, tei tw tz tz tz tq tk tw, teng tg tg tg tg tg tt tt, ti ti ti ti ti ti ti ti,
    tian tm tm tm tm tw tf tj, tiao tn tc tc tc tz tb tk, tie tp tx tx tx tx td tm, ting tk ty t; t; ty t; tq,
    tong ts ts ts ts ts th ty, tou tz tb tb tb tb tz tp, tu tu tu tu tu tu tu tu, tuan tr tr tr tr tp tl tc,
    tui tv tv tv tv tm tn tv, tun ty tp tp tp tn tm tz, tuo to to to to to to to, wa wa wa wa wa wa wa wa,
    wai wd wl wl wl wl wp ws, wan wj wj wj wj wj wr wf, wang wh wh wh wh wh ws wg, wei ww wz wz wz wq wk ww,
    wen wf wf wf wf wf ww wr, weng wg wg wg wg wg wt wt, wo wo wo wo wo wo wo wo, wu wu wu wu wu wu wu wu,
    xi xi xi xi xi xi xi xi, xia xx xw xw xw xd xx xb, xian xm xm xm xm xw xf xj, xiang xl xd xd xd xt xg xh,
    xiao xn xc xc xc xz xb xk, xie xp xx xx xx xx xd xm, xin xb xn xn xn xc xy xl, xing xk xy x; x; xy x; xq,
    xiong xs xs xs xs xs xh xy, xiu xq xq xq xq xr xj xn, xu xu xu xu xu xu xu xu, xuan xr xr xr xr xp xl xc,
    xue xt xt xt xt xm xn xx, xun xy xp xp xp xn xm xz, ya ya ya ya ya ya ya ya, yan yj yj yj yj yj yr yf,
    yang yh yh yh yh yh ys yg, yao yc yk yk yk yk yq yd, ye ye ye ye ye ye ye ye, yi yi yi yi yi yi yi yi,
    yin yb yn yn yn yc yy yl, ying yk yy y; y; yy y; yq, yo yo yo yo yo yo yo yo, yong ys ys ys ys ys yh yy,
    you yz yb yb yb yb yz yp, yu yu yu yu yu yu yu yu, yuan yr yr yr yr yp yl yc, yue yt yt yt yt ym yn yx,
    yun yy yp yp yp yn ym yz, za za za za za za za za, zai zd zl zl zl zl zp zs, zan zj zj zj zj zj zr zf,
    zang zh zh zh zh zh zs zg, zao zc zk zk zk zk zq zd, ze ze ze ze ze ze ze ze, zei zw zz zz zz zq zk zw,
    zen zf zf zf zf zf zw zr, zeng zg zg zg zg zg zt zt, zha va va va va aa ua va, zhai vd vl vl vl al up vs,
    zhan vj vj vj vj aj ur vf, zhang vh vh vh vh ah us vg, zhao vc vk vk vk ak uq vd, zhe ve ve ve ve ae ue ve,
    zhei vw vz vz vz aq uk vw, zhen vf vf vf vf af uw vr, zheng vg vg vg vg ag ut vt, zhi vi vi vi vi ai ui vi,
    zhong vs vs vs vs as uh vy, zhou vz vb vb vb ab uz vp, zhu vu vu vu vu au uu vu, zhua vx vw vw vw ad ux vb,
    zhuai vk vy vy vy ac uy vx, zhuan vr vr vr vr ap ul vc, zhuang vl vd vd vd at ug vh, zhui vv vv vv vv am un vv,
    zhun vy vp vp vp an um vz, zhuo vo vo vo vo ao uo vo, zi zi zi zi zi zi zi zi, zong zs zs zs zs zs zh zy,
    zou zz zb zb zb zb zz zp, zu zu zu zu zu zu zu zu, zuan zr zr zr zr zp zl zc, zui zv zv zv zv zm zn zv,
    zun zy zp zp zp zn zm zz, zuo zo zo zo zo zo zo zo
    """

    /// The other two-key spellings a scheme takes for a syllable (its derive rules): "ju" is
    /// also "jv" in 小鹤, "an" is "aj" or "oj" in 微软. Each line: layout: syllable keys…, …
    static let otherRows = """
    flypy: ai ad, an aj, ao ac, ei ew, en ef, ju jv, ou oz, qu qv, xu xv, yu yv
    ziranma: ai al, an aj, ao ak, ei ez, en ef, ju jv, ou ob, qu qv, xu xv, yu yv
    mspy: a oa, ai ol, an oj, ang oh, ao ok, e oe, ei oz, en of, eng og, er or, ju jy, jue jv, lue lv, lve lv, nue nv, nve nv, ou ob, qu qy, que qv, xu xy, xue xv, yu yy, yue yv
    sogou: a oa, ai ol, an oj, ang oh, ao ok, e oe, ei oz, en of, eng og, er or, ju jy, ou ob, qu qy, xu xy, yu yy
    ziguang: ju jv, qu qv, xu xv, yu yv
    jiajia: a oa, ai os, an of, ang og, ao od, e oe, ei ow, en or, eng ot, er oq, ju jv, ou op, qu qv, xu xv, yu yv
    """

    static let codes: [String: [String]] = Dictionary(uniqueKeysWithValues: rows
        .split(whereSeparator: { $0 == "," || $0.isNewline })
        .compactMap { entry in
            let fields = entry.split(separator: " ").map(String.init)
            return fields.count == columns.count + 1 ? (fields[0], Array(fields.dropFirst())) : nil
        })

    /// layout -> syllable -> its other spellings.
    static let others: [String: [String: [String]]] = Dictionary(uniqueKeysWithValues: otherRows
        .split(whereSeparator: \.isNewline)
        .map { line in
            let halves = line.split(separator: ":")
            let entries = halves[1].split(separator: ",").map { $0.split(separator: " ").map(String.init) }
            return (String(halves[0]), Dictionary(uniqueKeysWithValues: entries.map { ($0[0], Array($0.dropFirst())) }))
        })
}
