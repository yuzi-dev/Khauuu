-- Migration: Add webhook functionality for real-time notifications
-- This migration adds a trigger to call the publish endpoint whenever a new notification is created

-- Create function to publish notification via webhook
CREATE OR REPLACE FUNCTION publish_notification_webhook()
RETURNS TRIGGER AS $$
DECLARE
    webhook_url TEXT;
    payload JSONB;
    response_status INTEGER;
BEGIN
    -- Get the webhook URL from environment or use default
    webhook_url := COALESCE(
        current_setting('app.webhook_url', true),
        'http://localhost:3000/api/notifications/publish'
    );
    
    -- Build the payload
    payload := jsonb_build_object(
        'notification_id', NEW.id,
        'recipient_id', NEW.recipient_id,
        'type', NEW.type,
        'title', NEW.title,
        'message', NEW.message,
        'data', NEW.data,
        'created_at', NEW.created_at
    );
    
    -- Make HTTP POST request to webhook URL
    -- Note: This requires the http extension to be enabled
    BEGIN
        SELECT status INTO response_status
        FROM http_post(
            webhook_url,
            payload::text,
            'application/json'
        );
        
        -- Log success (optional)
        RAISE NOTICE 'Notification webhook called successfully for notification %', NEW.id;
        
    EXCEPTION WHEN OTHERS THEN
        -- Log error but don't fail the transaction
        RAISE WARNING 'Failed to call notification webhook for notification %: %', NEW.id, SQLERRM;
    END;
    
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Create trigger to call webhook after notification insert
DROP TRIGGER IF EXISTS trigger_publish_notification_webhook ON notifications;
CREATE TRIGGER trigger_publish_notification_webhook
    AFTER INSERT ON notifications
    FOR EACH ROW
    EXECUTE FUNCTION publish_notification_webhook();

-- Alternative approach using pg_notify for systems without http extension
-- This sends a PostgreSQL notification that can be listened to by the application

CREATE OR REPLACE FUNCTION notify_new_notification()
RETURNS TRIGGER AS $$
DECLARE
    payload JSONB;
BEGIN
    -- Build the payload
    payload := jsonb_build_object(
        'notification_id', NEW.id,
        'recipient_id', NEW.recipient_id,
        'type', NEW.type,
        'title', NEW.title,
        'message', NEW.message,
        'data', NEW.data,
        'created_at', NEW.created_at
    );
    
    -- Send PostgreSQL notification
    PERFORM pg_notify('new_notification', payload::text);
    
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Create trigger for pg_notify approach
DROP TRIGGER IF EXISTS trigger_notify_new_notification ON notifications;
CREATE TRIGGER trigger_notify_new_notification
    AFTER INSERT ON notifications
    FOR EACH ROW
    EXECUTE FUNCTION notify_new_notification();

-- Grant necessary permissions
GRANT EXECUTE ON FUNCTION publish_notification_webhook TO authenticated;
GRANT EXECUTE ON FUNCTION notify_new_notification TO authenticated;

-- Instructions for enabling http extension (if needed):
-- This migration includes both HTTP webhook and pg_notify approaches
-- For HTTP webhooks, you need to enable the http extension:
-- CREATE EXTENSION IF NOT EXISTS http;
-- 
-- For pg_notify approach, you can listen to notifications in your application
-- using PostgreSQL's LISTEN/NOTIFY mechanism