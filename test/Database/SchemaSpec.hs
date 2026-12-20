{-# LANGUAGE NoImplicitPrelude #-}

module Database.SchemaSpec (spec) where

import Database.Schema (SchemaMode (..), parseSchemaMode)
import Prelude
import Test.Hspec

spec :: Spec
spec = describe "database schema mode" $ do
    it "uses the development migration path when no mode is configured" $
        parseSchemaMode Nothing `shouldBe` Right MigrateSchema
    it "allows the development migration mode to be selected explicitly" $
        parseSchemaMode (Just "migrate") `shouldBe` Right MigrateSchema
    it "uses the DDL-free production path for verify" $
        parseSchemaMode (Just "verify") `shouldBe` Right VerifySchema
    it "rejects an empty or invalid setting instead of enabling migrations" $
        map parseSchemaMode [Just "", Just "verfiy", Just "VERIFY"]
            `shouldBe` replicate 3 (Left "YESOD_SCHEMA_MODE must be migrate or verify")
