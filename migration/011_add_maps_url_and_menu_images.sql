-- =====================================================
-- Migration: 011_add_maps_url_and_menu_images.sql
-- Description: Adds maps_url column to restaurants table and menu_images column to menu table
-- Dependencies: Run after 010_fix_follows_foreign_keys.sql
-- =====================================================

-- =====================================================
-- ADD MAPS_URL COLUMN TO RESTAURANTS TABLE
-- =====================================================

-- Add maps_url column to store Google Maps or other map service URLs
ALTER TABLE public.restaurants 
ADD COLUMN IF NOT EXISTS maps_url VARCHAR(500);

-- Add comment to describe the column
COMMENT ON COLUMN public.restaurants.maps_url IS 'URL to Google Maps or other map service for the restaurant location';

-- =====================================================
-- ADD MENU_IMAGES COLUMN TO MENU TABLE
-- =====================================================

-- Add menu_images column to store array of image URLs for menu items
ALTER TABLE public.menu 
ADD COLUMN IF NOT EXISTS menu_images JSONB;

-- Add comment to describe the column
COMMENT ON COLUMN public.menu.menu_images IS 'Array of image URLs for menu item photos';

-- =====================================================
-- CREATE INDEXES FOR PERFORMANCE
-- =====================================================

-- Create index on maps_url for faster lookups (if needed for filtering)
CREATE INDEX IF NOT EXISTS idx_restaurants_maps_url 
ON public.restaurants(maps_url) 
WHERE maps_url IS NOT NULL;

-- Create GIN index on menu_images JSONB column for efficient queries
CREATE INDEX IF NOT EXISTS idx_menu_menu_images 
ON public.menu USING GIN (menu_images) 
WHERE menu_images IS NOT NULL;

-- =====================================================
-- UPDATE TIMESTAMPS
-- =====================================================

-- Update the updated_at timestamp for restaurants table when maps_url is modified
CREATE OR REPLACE FUNCTION update_restaurants_updated_at()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Create trigger for restaurants table if it doesn't exist
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_trigger 
        WHERE tgname = 'trigger_update_restaurants_updated_at'
    ) THEN
        CREATE TRIGGER trigger_update_restaurants_updated_at
            BEFORE UPDATE ON public.restaurants
            FOR EACH ROW
            EXECUTE FUNCTION update_restaurants_updated_at();
    END IF;
END $$;

-- Update the updated_at timestamp for menu table when menu_images is modified
CREATE OR REPLACE FUNCTION update_menu_updated_at()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Create trigger for menu table if it doesn't exist
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_trigger 
        WHERE tgname = 'trigger_update_menu_updated_at'
    ) THEN
        CREATE TRIGGER trigger_update_menu_updated_at
            BEFORE UPDATE ON public.menu
            FOR EACH ROW
            EXECUTE FUNCTION update_menu_updated_at();
    END IF;
END $$;

-- =====================================================
-- VALIDATION AND CONSTRAINTS
-- =====================================================

-- Add constraint to ensure maps_url is a valid URL format (optional)
ALTER TABLE public.restaurants 
ADD CONSTRAINT IF NOT EXISTS chk_maps_url_format 
CHECK (maps_url IS NULL OR maps_url ~* '^https?://.*');

-- =====================================================
-- ROLLBACK INSTRUCTIONS (for reference)
-- =====================================================

/*
-- To rollback this migration, run the following commands:

-- Remove columns
ALTER TABLE public.restaurants DROP COLUMN IF EXISTS maps_url;
ALTER TABLE public.menu DROP COLUMN IF EXISTS menu_images;

-- Drop indexes
DROP INDEX IF EXISTS idx_restaurants_maps_url;
DROP INDEX IF EXISTS idx_menu_menu_images;

-- Drop triggers
DROP TRIGGER IF EXISTS trigger_update_restaurants_updated_at ON public.restaurants;
DROP TRIGGER IF EXISTS trigger_update_menu_updated_at ON public.menu;

-- Drop functions
DROP FUNCTION IF EXISTS update_restaurants_updated_at();
DROP FUNCTION IF EXISTS update_menu_updated_at();

-- Remove constraints
ALTER TABLE public.restaurants DROP CONSTRAINT IF EXISTS chk_maps_url_format;
*/