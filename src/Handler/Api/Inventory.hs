{-# LANGUAGE FlexibleContexts #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Handler.Api.Inventory where

import qualified Auth.Permissions as Perm
import Auth.RBAC
import qualified Data.Aeson as A
import Data.Aeson.Types (parseMaybe)
import Data.Char (isAsciiUpper)
import qualified Data.Map.Strict as M
import qualified Data.Set as Set
import qualified Data.Text as T
import Data.Time (addDays)
import Database.Depreciation
import Database.Persist.Sql (Single (..), fromSqlKey, rawSql, toSqlKey)
import Handler.Api.Choices
import Handler.Api.HistoryRange
import Import
import qualified Prelude as P

validCurrency :: Text -> Bool
validCurrency code = T.length code == 3 && T.all isAsciiUpper code

type InventoryDB = ReaderT SqlBackend Handler
type Access = Text -> CompanyId -> Maybe SiteLocationId -> Maybe UserId -> Bool

access :: AuthContext -> InventoryDB Access
access ctx = fst <$> authorizedBy ctx

type GrantFor = Text -> CompanyId -> Maybe SiteLocationId -> Maybe UserId -> Maybe MembershipId

authorizedBy :: AuthContext -> InventoryDB (Access, GrantFor)
authorizedBy ctx = do
    actor <- grants (acActor ctx) (acActorRole ctx)
    target <- if acImpersonating ctx then grants (acEffective ctx) (acRole ctx) else pure actor
    let evidence p c s u = target p c s u >> actor p c s u
    pure (\p c s u -> isJust (evidence p c s u), evidence)
  where
    grants (Entity uid user) roles = do
        links <- selectList [UserSiteLocationUserId ==. uid] []
        current <- loadActiveMemberships uid
        let permitted = Set.fromList (map entityKey roles)
        rules <- forM (filter ((`Set.member` permitted) . membershipRoleId . entityVal) current) $ \(Entity mid grant) -> do
            let rid = membershipRoleId grant
            perms <- loadRolePermissionCodes rid
            scope <- fmap (inventoryScopeScope . entityVal) <$> getBy (UniqueScope rid)
            pure $ \p c s u ->
                mid
                    <$ guard
                        ( Set.member (Perm.inventory p) perms && case scope of
                            Just "all" -> True
                            Just "company" -> userCompanyId user == Just c
                            Just "sites" -> maybe False (\sid -> any ((== sid) . userSiteLocationSiteLocationId . entityVal) links) s
                            Just "personal" -> u == Just uid && userCompanyId user == Just c
                            _ -> False
                        )
        pure $ \p c s u -> headMay $ mapMaybe (\rule -> rule p c s u) rules

requireGrant :: Maybe MembershipId -> InventoryDB MembershipId
requireGrant = maybe (lift $ permissionDenied "Outside your inventory permissions") pure

allowed :: Access -> Asset -> Text -> Bool
allowed can a p = can p (assetCompanyId a) (Just $ assetSite a) (assetHolder a)

checkAccess :: Bool -> InventoryDB ()
checkAccess ok = unless ok $ lift $ permissionDenied "Outside your inventory permissions"

ensure :: Bool -> Text -> InventoryDB ()
ensure ok msg = unless ok $ lift $ invalidArgs [msg]

field :: (FromJSON a) => A.Object -> A.Key -> InventoryDB a
field o k = maybe (lift $ invalidArgs ["Missing or invalid " <> tshow k]) pure (parseMaybe (A..: k) o)

optionalField :: (FromJSON a) => A.Object -> A.Key -> InventoryDB (Maybe a)
optionalField o k = maybe (lift $ invalidArgs ["Invalid " <> tshow k]) pure (parseMaybe (A..:? k) o)

label :: A.Object -> A.Key -> InventoryDB Text
label o k = do
    t <- T.strip <$> field o k
    ensure (not (T.null t) && T.length t <= 1000) "Enter a nonempty value up to 1000 characters"
    pure t

assignmentSite :: SiteLocationId -> InventoryDB SiteLocation
assignmentSite sid = do
    selected <- lockedSite sid
    case selected of
        Just site | siteLocationIsActive site -> pure site
        _ -> lift $ invalidArgs ["Choose an active site"]

validateHolder :: CompanyId -> Maybe UserId -> InventoryDB ()
validateHolder c holder = forM_ holder $ \uid -> do
    rows <-
        rawSql
            "select id from \"user\" where id=? and company_id=? and is_active for share"
            [toPersistValue uid, toPersistValue c] ::
            InventoryDB [Single Int64]
    ensure (not $ null rows) "Choose an active user in this company"

validateAssignment :: CompanyId -> SiteLocationId -> Maybe UserId -> InventoryDB SiteLocation
validateAssignment c sid holder = do
    site <- assignmentSite sid
    ensure (siteLocationCompanyId site == c) "Choose a site in this company"
    validateHolder c holder
    pure site

events :: AssetId -> InventoryDB [AssetEvent]
events aid = map entityVal <$> selectList [AssetEventAssetId ==. aid] [Asc AssetEventId]

event :: AuthContext -> MembershipId -> UTCTime -> Entity Asset -> Text -> Text -> AssetEvent
event ctx membership now (Entity aid a) kind note =
    AssetEvent
        aid
        (entityKey $ acActor ctx)
        (Just membership)
        now
        (utctDay now)
        kind
        note
        (assetSite a)
        (assetHolder a)
        Nothing
        Nothing
        Nothing
        Nothing

-- Role grants are evaluated inside the database before LIMIT and COUNT.
scopeSql :: Text -> Text -> Text -> Text -> Text
scopeSql permission company site holder =
    "exists (select 1 from current_membership m join role_permission rp on rp.role_id=m.role_id "
        <> "join permission p on p.id=rp.permission_id join inventory_scope sc on sc.role_id=m.role_id "
        <> "join \"user\" u on u.id=m.user_id where m.user_id=? and p.code='"
        <> permission
        <> "' and "
        <> "(sc.scope='all' or (sc.scope='company' and u.company_id="
        <> company
        <> ") or "
        <> "(sc.scope='sites' and exists (select 1 from user_site_location us where us.user_id=u.id and us.site_location_id="
        <> site
        <> ")) or "
        <> "(sc.scope='personal' and u.id="
        <> holder
        <> " and u.company_id="
        <> company
        <> ")))"

scoped :: AuthContext -> Text -> Text -> Text -> Text -> (Text, [PersistValue])
scoped ctx perm c s h =
    let predicate = scopeSql ("inventory." <> perm) c s h
        actor = toPersistValue (entityKey (acActor ctx))
        target = toPersistValue (entityKey (acEffective ctx))
     in if acImpersonating ctx
            then ("(" <> predicate <> " and " <> predicate <> ")", [actor, target])
            else (predicate, [actor])

findIds :: Text -> [PersistValue] -> InventoryDB [Int64]
findIds sql params = map unSingle <$> (rawSql sql params :: InventoryDB [Single Int64])

orderedEntities :: (ToBackendKey SqlBackend record) => [Int64] -> [Entity record] -> [Entity record]
orderedEntities ids rows = mapMaybe (\i -> M.lookup i indexed) ids
  where
    indexed = M.fromList [(fromSqlKey k, row) | row@(Entity k _) <- rows]

getApiInventoryR :: Handler Value
getApiInventoryR = do
    ctx <- requirePermission (Perm.inventory "view")
    let getSearch k = T.take 100 . T.strip . fromMaybe "" <$> lookupGetParam k
    companySearch <- getSearch "companySearch"
    siteSearch <- getSearch "siteSearch"
    userSearch <- getSearch "userSearch"
    categorySearch <- getSearch "categorySearch"
    selected <- (>>= readMay) <$> lookupGetParam "company" :: Handler (Maybe Int64)
    runDB $ do
        can <- access ctx
        let (visibility, vp) = scoped ctx "view" "s.company_id" "s.id" "a.holder"
            companyVisible =
                "exists (select 1 from site_location s left join asset a on a.site=s.id where s.company_id=c.id and "
                    <> visibility
                    <> ")"
            patternFor x = toPersistValue ("%" <> x <> "%" :: Text)
        companyIds <-
            findIds
                ( "select c.id from company c where "
                    <> companyVisible
                    <> " and (c.name ilike ? or c.id=?) order by (c.id=?) desc,c.name,c.id limit 50"
                )
                (vp ++ [patternFor companySearch, toPersistValue selected, toPersistValue selected])
        let chosen = (selected >>= (\n -> if n `elem` companyIds then Just n else Nothing)) <|> headMay companyIds
        companies <- orderedEntities companyIds <$> selectList [CompanyId <-. map toSqlKey companyIds] []
        case chosen of
            Nothing ->
                pure
                    $ object
                        [ "companies" .= ([] :: [Value])
                        , "sites" .= ([] :: [Value])
                        , "users" .= ([] :: [Value])
                        , "categories" .= ([] :: [Value])
                        ]
            Just cRaw -> do
                let c = toSqlKey cRaw :: CompanyId
                    (siteAccess, sp) = scoped ctx "view" "s.company_id" "s.id" "a.holder"
                    (transferAccess, tp) = scoped ctx "transfer" "s.company_id" "s.id" "a.holder"
                transferSites <-
                    findIds
                        ( "select s.id from site_location s left join asset a on a.site=s.id where s.company_id=? and "
                            <> transferAccess
                            <> " limit 1"
                        )
                        (toPersistValue c : tp)
                let canTransfer = not (null transferSites)
                siteIds <-
                    findIds
                        ( "select distinct s.id from site_location s left join asset a on a.site=s.id where s.company_id=? and s.is_active and s.name ilike ? and "
                            <> (if canTransfer then "true" else siteAccess)
                            <> " order by s.id limit 50"
                        )
                        ([toPersistValue c, patternFor siteSearch] ++ if canTransfer then [] else sp)
                sites <- orderedEntities siteIds <$> selectList [SiteLocationId <-. map toSqlKey siteIds] []
                userIds <-
                    if canTransfer
                        || any
                            (\(Entity sid _) -> can "assign" c (Just sid) Nothing || can "report" c (Just sid) Nothing)
                            sites
                        then
                            findIds
                                "select id from \"user\" where company_id=? and is_active and (first_name || ' ' || last_name || ' ' || email) ilike ? order by last_name,first_name,id limit 50"
                                [toPersistValue c, patternFor userSearch]
                        else pure []
                users <- orderedEntities userIds <$> selectList [UserId <-. map toSqlKey userIds] []
                categoryIds <-
                    findIds
                        "select id from asset_category where company_id=? and name ilike ? order by name,id limit 50"
                        [toPersistValue c, patternFor categorySearch]
                categories <-
                    orderedEntities categoryIds <$> selectList [AssetCategoryId <-. map toSqlKey categoryIds] []
                currencies <- selectList [InventoryCurrencyCompanyId <-. map entityKey companies] []
                let actions sid =
                        [ x
                        | x <-
                            ["register", "assign", "transfer", "categories", "settings", "bulk", "currency", "report", "value"]
                        , can x c (Just sid) Nothing
                        ]
                    money = any (\(Entity sid _) -> can "cost" c (Just sid) Nothing) sites || can "cost" c Nothing Nothing
                pure
                    $ object
                        [ "companies"
                            .= [ object
                                    [ "id" .= cid
                                    , "name" .= companyName v
                                    , "currency"
                                        .= headMay [inventoryCurrencyCode x | Entity _ x <- currencies, inventoryCurrencyCompanyId x == cid]
                                    ]
                               | Entity cid v <- companies
                               ]
                        , "sites"
                            .= [ object ["id" .= sid, "name" .= siteLocationName v, "company" .= c, "actions" .= actions sid]
                               | Entity sid v <- sites
                               ]
                        , "users"
                            .= [object ["id" .= uid, "name" .= formatFullName v, "company" .= c] | Entity uid v <- users]
                        , "categories"
                            .= [ object
                                    ( ["id" .= cid, "company" .= c, "name" .= assetCategoryName v]
                                        ++ ["life" .= assetCategoryLife v | money]
                                        ++ ["residual" .= assetCategoryResidual v | money]
                                    )
                               | Entity cid v <- categories
                               ]
                        ]

receiving :: Access -> Asset -> AssetTransfer -> Bool
receiving can a t = can "transfer" (assetCompanyId a) (Just $ assetTransferDestination t) Nothing

getApiAssetsR :: Handler Value
getApiAssetsR = do
    ctx <- requirePermission (Perm.inventory "view")
    query <- T.take 100 . T.strip . fromMaybe "" <$> lookupGetParam "q"
    queue <- isJust <$> lookupGetParam "pending"
    direction <- lookupGetParam "transfer"
    rawPage <- lookupGetParam "page"
    let page = fromMaybe 0 (rawPage >>= readMay) :: Int
    when (page < 0 || page > 100000) $ invalidArgs ["Invalid page"]
    runDB $ do
        can <- access ctx
        let (viewSql, viewParams) = scoped ctx "view" "a.company_id" "a.site" "a.holder"
            (receiveSql, receiveParams) = scoped ctx "transfer" "a.company_id" "t.destination" "null"
            (valueSql, valueParams) = scoped ctx "value" "a.company_id" "a.site" "a.holder"
            (sendSql, sendParams) = scoped ctx "transfer" "a.company_id" "a.site" "a.holder"
            (directionSql, directionParams) = case direction of
                Just "incoming" ->
                    ( " and exists (select from asset_transfer t where t.asset_id=a.id and " <> receiveSql <> ")"
                    , receiveParams
                    )
                Just "outgoing" ->
                    ( " and " <> sendSql <> " and exists (select from asset_transfer t where t.asset_id=a.id)"
                    , sendParams
                    )
                _ -> ("", [])
            filterSql =
                if queue
                    then
                        " and "
                            <> valueSql
                            <> " and not exists (select 1 from asset_event e where e.asset_id=a.id and e.kind='value')"
                    else ""
            clause =
                " from asset a where ("
                    <> viewSql
                    <> " or exists (select 1 from asset_transfer t where t.asset_id=a.id and "
                    <> receiveSql
                    <> "))"
                    <> directionSql
                    <> filterSql
                    <> " and (a.id::text=? or a.tag ilike ? or a.name ilike ?)"
            params =
                viewParams
                    ++ receiveParams
                    ++ directionParams
                    ++ (if queue then valueParams else [])
                    ++ [toPersistValue query, toPersistValue ("%" <> query <> "%"), toPersistValue ("%" <> query <> "%")]
        counts <- rawSql ("select count(*)" <> clause) params :: InventoryDB [Single Int64]
        ids <-
            findIds
                ("select a.id" <> clause <> " order by a.id desc limit 50 offset ?")
                (params ++ [toPersistValue (page * 50)])
        ents <- selectList [AssetId <-. map toSqlKey ids] [Desc AssetId]
        rows <- assetRows can ents
        pure $ object ["items" .= rows, "total" .= sum (map unSingle counts)]

assetRows :: Access -> [Entity Asset] -> InventoryDB [Value]
assetRows can ents = do
    let ids = map entityKey ents
        assets = map entityVal ents
        indexed rows = M.fromList [(k, v) | Entity k v <- rows]
        required table k = maybe (lift notFound) pure (M.lookup k table)
    transfers <- selectList [AssetTransferAssetId <-. ids] []
    let pendingTransfers = M.fromList [(assetTransferAssetId t, t) | Entity _ t <- transfers]
    sites <- indexed <$> selectList [SiteLocationId <-. map assetSite assets] []
    companies <- indexed <$> selectList [CompanyId <-. map assetCompanyId assets] []
    users <- indexed <$> selectList [UserId <-. mapMaybe assetHolder assets] []
    valued <-
        Set.fromList
            . map (assetEventAssetId . entityVal)
            <$> selectList [AssetEventAssetId <-. ids, AssetEventKind ==. "value"] []
    forM ents $ \(Entity aid a) -> do
        let ok = allowed can a
            transfer = M.lookup aid pendingTransfers
            pending = Set.notMember aid valued
        checkAccess (ok "view" || maybe False (receiving can a) transfer)
        site <- required sites (assetSite a)
        comp <- required companies (assetCompanyId a)
        holder <- traverse (required users) (assetHolder a)
        pure
            $ object
                [ "id" .= aid
                , "tag" .= assetTag a
                , "name" .= assetName a
                , "company" .= assetCompanyId a
                , "companyName" .= companyName comp
                , "category" .= assetGroupRef a
                , "site" .= assetSite a
                , "siteName" .= siteLocationName site
                , "user" .= assetHolder a
                , "holder" .= fmap formatFullName holder
                , "pending" .= pending
                , "destination" .= fmap assetTransferDestination transfer
                , "actions"
                    .= ( [ p
                         | p <-
                            ["edit", "assign", "transfer", "damage", "cost", "approve", "backdate", "value", "settings", "view"]
                         , ok p
                         ]
                            ++ ["accept" | maybe False (receiving can a) transfer]
                       )
                ]

getApiAssetR :: AssetId -> Handler Value
getApiAssetR aid = do
    ctx <- requirePermission (Perm.inventory "view")
    runDB $ do
        can <- access ctx
        ent <- getJustEntity aid
        assetRows can [ent] >>= maybe (lift notFound) pure . headMay

getApiAssetHistoryR :: AssetId -> Handler Value
getApiAssetHistoryR aid = do
    ctx <- requirePermission (Perm.inventory "view")
    range@(start, end) <- historyRange
    today <- utctDay <$> liftIO getCurrentTime
    runDB $ do
        can <- access ctx
        a <- getJust aid
        checkAccess (allowed can a "view")
        es <- events aid
        let money = allowed can a "cost"
            cutoff = min today (fromMaybe today end)
            b = valuation cutoff es
            opening = start >>= (\d -> book <$> valuation (addDays (-1) d) es)
            month d =
                object
                    [ "date" .= d
                    , "original" .= (book <$> valuation d (knownAt d es))
                    , "updated" .= (book <$> valuation d es)
                    ]
            months = case b of
                Nothing -> []
                Just balance ->
                    map month
                        $ takeWhile (>= max (service balance) (fromMaybe (service balance) start))
                        $ P.iterate previousMonth cutoff
            visible =
                [e | e <- es, containsDay range (assetEventEffective e), money || isNothing (assetEventCurrency e)]
            mids = ordNub $ mapMaybe assetEventActorMembership visible
            people = ordNub $ map assetEventActor visible ++ mapMaybe assetEventHolder visible
        users <- selectList [UserId <-. people] []
        sites <- selectList [SiteLocationId <-. ordNub (map assetEventSite visible)] []
        memberships <- selectList [MembershipId <-. mids] []
        let grantRoles = M.fromList [(mid, membershipRoleId m) | Entity mid m <- memberships]
        roles <- selectList [RoleId <-. M.elems grantRoles] []
        let names = M.fromList [(rid, roleName r) | Entity rid r <- roles]
            personNames = M.fromList [(key, formatFullName u) | Entity key u <- users]
            siteNames = M.fromList [(key, siteLocationName site) | Entity key site <- sites]
        entries <- forM visible $ \e -> do
            actor <- maybe (lift notFound) pure $ M.lookup (assetEventActor e) personNames
            site <- maybe (lift notFound) pure $ M.lookup (assetEventSite e) siteNames
            let holder = assetEventHolder e >>= (`M.lookup` personNames)
            pure
                $ object
                    ( [ "date" .= assetEventEffective e
                      , "recorded" .= assetEventRecorded e
                      , "action" .= assetEventKind e
                      , "actor" .= actor
                      , "role" .= (assetEventActorMembership e >>= (`M.lookup` grantRoles) >>= (`M.lookup` names))
                      , "note" .= assetEventNote e
                      , "site" .= site
                      , "user" .= holder
                      ]
                        ++ if money
                            then
                                [ "amount" .= assetEventAmount e
                                , "currency" .= assetEventCurrency e
                                , "life" .= assetEventLife e
                                , "residual" .= assetEventResidual e
                                ]
                            else []
                    )
        pure
            $ object
                ( ["items" .= entries]
                    ++ if money
                        then
                            [ "months" .= months
                            , "opening" .= opening
                            , "book" .= fmap book b
                            , "depreciation" .= fmap (round . charged :: Balance -> Int64) b
                            , "currency" .= headMay (mapMaybe assetEventCurrency es)
                            ]
                        else []
                )

postApiAssetsR :: Handler Value
postApiAssetsR = do
    ctx <- requirePermission (Perm.inventory "register")
    o <- requireCheckJsonBody
    now <- liftIO getCurrentTime
    runDB $ do
        (can, proof) <- authorizedBy ctx
        sid <- field o "site"
        c <- siteLocationCompanyId <$> assignmentSite sid
        membership <- requireGrant (proof "register" c (Just sid) Nothing)
        uid <- optionalField o "user"
        when (isJust uid) $ checkAccess (can "assign" c (Just sid) Nothing)
        validateHolder c uid
        cid <- field o "category"
        cat <- get cid >>= maybe (lift $ invalidArgs ["Choose an existing category"]) pure
        ensure (assetCategoryCompanyId cat == c) "Category belongs to another company"
        tag <- label o "tag"
        name <- label o "name"
        let a = Asset c tag name cid sid uid now
        key <- insertUnique a
        aid <- maybe (lift $ invalidArgs ["This asset tag already exists in the company"]) pure key
        insert_
            (event ctx membership now (Entity aid a) "register" name)
                { assetEventLife = Just (assetCategoryLife cat)
                , assetEventResidual = Just (assetCategoryResidual cat)
                }
        pure $ object ["id" .= aid]

lockAsset :: AssetId -> InventoryDB ()
lockAsset aid =
    void
        ( rawSql "SELECT id FROM asset WHERE id=? FOR UPDATE" [toPersistValue aid] ::
            InventoryDB [Single Int64]
        )

patchApiAssetR :: AssetId -> Handler Value
patchApiAssetR aid = do
    ctx <- requirePermission (Perm.inventory "view")
    o <- requireCheckJsonBody
    runDB $ do
        lockAsset aid
        now <- liftIO getCurrentTime
        (can, proof) <- authorizedBy ctx
        ent@(Entity _ a) <- getJustEntity aid
        action <- label o "action"
        transfer <- getBy (UniqueTransfer aid)
        when (action == "accept" && isNothing transfer) $ lift $ invalidArgs ["No pending transfer"]
        membership <- requireGrant $ case (action, transfer) of
            ("accept", Just (Entity _ pending)) -> proof "transfer" (assetCompanyId a) (Just $ assetTransferDestination pending) Nothing
            _ -> proof action (assetCompanyId a) (Just $ assetSite a) (assetHolder a)
        let ok = allowed can a
            c = assetCompanyId a
            today = utctDay now
            record = event ctx membership now ent action
            move sid uid = do
                update aid [AssetSite =. sid, AssetHolder =. uid]
                insert_
                    (record ("From site " <> tshow (fromSqlKey $ assetSite a)))
                        { assetEventKind = "accept"
                        , assetEventSite = sid
                        , assetEventHolder = uid
                        }
        unless (action == "accept") $ checkAccess (ok action && ok "view")
        case action of
            "edit" -> do
                name <- label o "name"
                update aid [AssetName =. name]
                insert_ (record name)
            "damage" -> label o "note" >>= insert_ . record
            "assign" -> do
                ensure (isNothing transfer) "Finish the pending transfer first"
                uid <- field o "user"
                void $ validateAssignment c (assetSite a) uid
                update aid [AssetHolder =. uid]
                insert_ (record ""){assetEventHolder = uid}
            "transfer" -> do
                sid <- field o "site"
                uid <- field o "user"
                ensure
                    (isNothing transfer && sid /= assetSite a)
                    "Choose a new destination with no transfer pending"
                destination <- validateAssignment c sid uid
                let t = AssetTransfer aid sid uid
                if receiving can a t
                    then move sid uid
                    else do
                        insert_ t
                        insert_ (record $ "Requested transfer to " <> siteLocationName destination)
            "accept" -> case transfer of
                Nothing -> ensure False "No pending transfer"
                Just (Entity tid t) -> do
                    checkAccess (receiving can a t)
                    expected <- field o "destination"
                    ensure (expected == assetTransferDestination t) "Destination changed"
                    void $ validateAssignment c expected (assetTransferHolder t)
                    move expected (assetTransferHolder t)
                    delete tid
            _ -> do
                curr <- getBy (UniqueCurrency c)
                code <-
                    maybe
                        (lift $ invalidArgs ["Set the company currency first"])
                        (pure . inventoryCurrencyCode . entityVal)
                        curr
                es <- events aid
                let financial d note = (record note){assetEventEffective = d, assetEventCurrency = Just code}
                case action of
                    "value" -> do
                        d <- field o "date"
                        amount <- field o "amount"
                        checkAccess (ok "value")
                        ensure
                            (d >= fromGregorian 1 1 1 && d <= today && isNothing (valuation today es))
                            "Check the service date or existing registration"
                        life <- optionalField o "life"
                        floorValue <- optionalField o "residual"
                        when (isJust life || isJust floorValue) $ checkAccess (ok "settings")
                        let l = fromMaybe 0 (life <|> headMay (mapMaybe assetEventLife es))
                            r = fromMaybe 0 (floorValue <|> headMay (mapMaybe assetEventResidual es))
                        validateTerms l r
                        ensure (amount >= r && amount <= maxMoney) "Cost must cover residual value"
                        insert_
                            ( financial
                                d
                                (if isJust life || isJust floorValue then "Individual override" else "Category defaults")
                            )
                                { assetEventAmount = Just amount
                                , assetEventLife = Just l
                                , assetEventResidual = Just r
                                }
                    "approve" -> do
                        amount <- field o "amount"
                        d <- fromMaybe today <$> optionalField o "date"
                        note <- label o "note"
                        checkAccess (d == today || ok "backdate")
                        ensure
                            (d <= today && amount > 0 && amount <= maxMoney && any ((== "damage") . assetEventKind) es)
                            "Record damage first and check date and amount"
                        let adjustment = (financial d note){assetEventAmount = Just amount}
                            valid day = maybe False (\b -> book b >= residual b) (valuation day (es ++ [adjustment]))
                        ensure
                            (all valid (d : today : [assetEventEffective e | e <- es, assetEventEffective e > d]))
                            "Reduction exceeds the remaining depreciable value"
                        insert_ adjustment
                    "settings" -> do
                        l <- field o "life"
                        r <- field o "residual"
                        validateTerms l r
                        ensure
                            (maybe False (\b -> book b >= r && addDays (fromIntegral l) (service b) > today) (valuation today es))
                            "Review the remaining life and residual value"
                        insert_
                            (financial today "Individual override"){assetEventLife = Just l, assetEventResidual = Just r}
                    _ -> ensure False "Unknown action"
        pure $ object ["id" .= aid]

-- JSON clients must be able to represent each minor-unit amount exactly.
maxMoney :: Int64
maxMoney = 9007199254740991

validateTerms :: Int -> Int64 -> InventoryDB ()
validateTerms l r =
    ensure
        (l > 0 && l <= 365250 && r >= 0 && r <= maxMoney)
        "Use a positive useful life in days and a nonnegative residual"

postApiInventoryR :: Handler Value
postApiInventoryR = do
    ctx <- requirePermission (Perm.inventory "view")
    o <- requireCheckJsonBody
    runDB $ do
        (can, proof) <- authorizedBy ctx
        c <- field o "company"
        company <- lockedCompany c
        ensure (isJust company) "Choose an existing company"
        action <- label o "action"
        let ok p = can p c Nothing Nothing
            done = pure $ object ["saved" .= True]
        case action of
            "currency" -> do
                checkAccess (ok action)
                code <- T.toUpper <$> label o "currency"
                ensure
                    (validCurrency code)
                    "Use a three-letter currency code"
                new <- insertUnique (InventoryCurrency c code)
                ensure (isJust new) "The company already has a currency"
                done
            "categories" -> do
                checkAccess (ok action)
                name <- label o "name"
                new <- insertUnique (AssetCategory c name 0 0)
                ensure (isJust new) "Duplicate category"
                done
            _ -> do
                checkAccess (ok "settings")
                cid <- field o "category"
                cat <- get cid >>= maybe (lift $ invalidArgs ["Choose an existing category"]) pure
                ensure (assetCategoryCompanyId cat == c) "Wrong company"
                l <- field o "life"
                r <- field o "residual"
                validateTerms l r
                if action == "settings"
                    then update cid [AssetCategoryLife =. l, AssetCategoryResidual =. r] >> done
                    else do
                        membership <- requireGrant (proof "bulk" c Nothing Nothing)
                        checkAccess (ok "cost")
                        ensure (action == "preview" || action == "bulk") "Unknown action"
                        ids <- ordNub <$> field o "ids"
                        ensure (not (null ids)) "Select assets"
                        d <- field o "date"
                        now <- liftIO getCurrentTime
                        ensure (d >= utctDay now) "Choose today or a future date"
                        rows <- forM (sort ids) $ \aid -> do
                            lockAsset aid
                            ent@(Entity _ a) <- getJustEntity aid
                            checkAccess (assetGroupRef a == cid)
                            es <- events aid
                            let change =
                                    (event ctx membership now ent "settings" "Bulk update")
                                        { assetEventEffective = d
                                        , assetEventCurrency = headMay (mapMaybe assetEventCurrency es)
                                        , assetEventLife = Just l
                                        , assetEventResidual = Just r
                                        }
                                projected xs = book <$> valuation d xs
                                skip =
                                    any
                                        (\e -> assetEventKind e `elem` ["settings", "value"] && assetEventNote e == "Individual override")
                                        es
                                        || maybe True (\b -> book b < r || addDays (fromIntegral l) (service b) <= d) (valuation d es)
                                row =
                                    object
                                        [ "id" .= aid
                                        , "before" .= projected es
                                        , "after" .= projected (if skip then es else es ++ [change])
                                        , "skip" .= skip
                                        , "revision" .= length es
                                        , "life" .= l
                                        , "residual" .= r
                                        , "date" .= d
                                        ]
                            pure (row, if skip then Nothing else Just change)
                        let preview = map fst rows
                        when (action == "bulk") $ do
                            confirmed <- field o "preview"
                            ensure (confirmed == preview) "Preview changed. Review again."
                            insertMany_ $ mapMaybe snd rows
                        pure $ object ["preview" .= preview]
